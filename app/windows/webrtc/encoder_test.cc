// Checks the encoder on a machine without a graphics card. A pretended card works like the real ones: it asks for
// pictures by events, finishes them later, first changes its format and describes the stream only once.
#include <windows.h>

#include <mferror.h>
#include <mftransform.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <deque>
#include <mutex>
#include <thread>

#include "api/environment/environment_factory.h"
#include "api/video/encoded_image.h"
#include "api/video/i420_buffer.h"
#include "api/video_codecs/builtin_video_decoder_factory.h"
#include "api/video_codecs/builtin_video_encoder_factory.h"
#include "api/video_codecs/video_decoder.h"
#include "api/video_codecs/video_decoder_factory.h"
#include "api/video_codecs/video_encoder_factory.h"
#include "api/video_codecs/video_encoder_software_fallback_wrapper.h"
#include "common_video/h264/h264_common.h"
#include "hardware_h264_encoder.h"
#include "modules/video_coding/include/video_error_codes.h"

using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;

namespace {

const webrtc::SdpVideoFormat kFormat("H264", {{"packetization-mode", "1"}, {"profile-level-id", "42e01f"}});
// As the app gets it from a server: another profile, another level, and more parameters.
const webrtc::SdpVideoFormat kOther("H264", {{"level-asymmetry-allowed", "1"}, {"packetization-mode", "1"}, {"profile-level-id", "4d0034"}, {"x-google-start-bitrate", "7000"}});
int failures = 0;

void Check(bool good, const char* what) {
  std::printf("%s: %s\n", good ? "ok" : "FAILED", what);
  if (!good) failures++;
}

class FakeCard : public RuntimeClass<RuntimeClassFlags<ClassicCom>, IMFTransform, IMFMediaEventGenerator, IMFShutdown> {
 public:
  // After stuck_after pictures the card stops answering.
  HRESULT RuntimeClassInitialize(IMFTransform* inner, int stuck_after) {
    inner_ = inner;
    stuck_after_ = stuck_after;
    MFCreateEventQueue(&events_);
    MFCreateAttributes(&attributes_, 2);
    attributes_->SetUINT32(MF_TRANSFORM_ASYNC, TRUE);
    worker_ = std::thread([this] { Work(); });
    return S_OK;
  }
  ~FakeCard() override { Shutdown(); }

  // The settings go straight to the encoder inside.
  STDMETHODIMP QueryInterface(REFIID id, void** object) override {
    if (id == __uuidof(ICodecAPI)) return inner_->QueryInterface(id, object);
    return RuntimeClass::QueryInterface(id, object);
  }

  STDMETHODIMP Shutdown() override {
    {
      std::lock_guard lock(mutex_);
      if (closed_) return S_OK;
      closed_ = true;
    }
    wake_.notify_all();
    if (worker_.joinable()) worker_.join();
    return events_->Shutdown();
  }
  STDMETHODIMP GetShutdownStatus(MFSHUTDOWN_STATUS*) override { return E_NOTIMPL; }

  STDMETHODIMP GetEvent(DWORD flags, IMFMediaEvent** event) override { return events_->GetEvent(flags, event); }
  STDMETHODIMP BeginGetEvent(IMFAsyncCallback* callback, IUnknown* state) override { return events_->BeginGetEvent(callback, state); }
  STDMETHODIMP EndGetEvent(IMFAsyncResult* result, IMFMediaEvent** event) override { return events_->EndGetEvent(result, event); }
  STDMETHODIMP QueueEvent(MediaEventType type, REFGUID extended, HRESULT status, const PROPVARIANT* value) override {
    return events_->QueueEventParamVar(type, extended, status, value);
  }

  STDMETHODIMP GetAttributes(IMFAttributes** attributes) override { return attributes_.CopyTo(attributes); }
  STDMETHODIMP GetStreamIDs(DWORD, DWORD*, DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP SetOutputType(DWORD id, IMFMediaType* type, DWORD flags) override {
    if (!MFGetAttributeUINT32(attributes_.Get(), MF_TRANSFORM_ASYNC_UNLOCK, FALSE)) return MF_E_TRANSFORM_ASYNC_LOCKED;
    if (change_ == Change::kAsked) {
      change_ = Change::kDone;
      Raise(METransformHaveOutput);
      return S_OK;
    }
    return inner_->SetOutputType(id, type, flags);
  }
  STDMETHODIMP SetInputType(DWORD id, IMFMediaType* type, DWORD flags) override { return inner_->SetInputType(id, type, flags); }
  STDMETHODIMP GetOutputAvailableType(DWORD id, DWORD, IMFMediaType** type) override { return inner_->GetOutputCurrentType(id, type); }
  STDMETHODIMP GetOutputCurrentType(DWORD id, IMFMediaType** type) override { return inner_->GetOutputCurrentType(id, type); }
  STDMETHODIMP GetOutputStreamInfo(DWORD id, MFT_OUTPUT_STREAM_INFO* info) override {
    const HRESULT result = inner_->GetOutputStreamInfo(id, info);
    info->dwFlags |= MFT_OUTPUT_STREAM_PROVIDES_SAMPLES;
    return result;
  }
  STDMETHODIMP ProcessMessage(MFT_MESSAGE_TYPE message, ULONG_PTR value) override {
    if (message == MFT_MESSAGE_NOTIFY_START_OF_STREAM) {
      Raise(METransformNeedInput);
      Raise(METransformNeedInput);
    }
    std::lock_guard lock(inner_mutex_);
    return inner_->ProcessMessage(message, value);
  }
  STDMETHODIMP ProcessInput(DWORD, IMFSample* sample, DWORD) override {
    {
      std::lock_guard lock(mutex_);
      waiting_.push_back(sample);
    }
    wake_.notify_all();
    return S_OK;
  }
  STDMETHODIMP ProcessOutput(DWORD, DWORD, MFT_OUTPUT_DATA_BUFFER* output, DWORD*) override {
    if (change_ == Change::kNone) {
      change_ = Change::kAsked;
      return MF_E_TRANSFORM_STREAM_CHANGE;
    }
    std::lock_guard lock(mutex_);
    if (ready_.empty()) return E_UNEXPECTED;
    output->pSample = ready_.front().Detach();
    ready_.pop_front();
    return S_OK;
  }

  STDMETHODIMP GetStreamLimits(DWORD*, DWORD*, DWORD*, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetStreamCount(DWORD*, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStreamInfo(DWORD, MFT_INPUT_STREAM_INFO*) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStreamAttributes(DWORD, IMFAttributes**) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputStreamAttributes(DWORD, IMFAttributes**) override { return E_NOTIMPL; }
  STDMETHODIMP DeleteInputStream(DWORD) override { return E_NOTIMPL; }
  STDMETHODIMP AddInputStreams(DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputAvailableType(DWORD, DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputCurrentType(DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStatus(DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputStatus(DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP SetOutputBounds(LONGLONG, LONGLONG) override { return E_NOTIMPL; }
  STDMETHODIMP ProcessEvent(DWORD, IMFMediaEvent*) override { return E_NOTIMPL; }

 private:
  enum class Change { kNone, kAsked, kDone };

  void Raise(MediaEventType type) { events_->QueueEventParamVar(type, GUID_NULL, S_OK, nullptr); }

  void Work() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    for (int count = 1;; count++) {
      ComPtr<IMFSample> sample;
      {
        std::unique_lock lock(mutex_);
        wake_.wait(lock, [this] { return closed_ || !waiting_.empty(); });
        if (closed_) break;
        sample = waiting_.front();
        waiting_.pop_front();
      }
      if (stuck_after_ && count > stuck_after_) continue;
      std::this_thread::sleep_for(std::chrono::milliseconds(2));
      std::lock_guard inner(inner_mutex_);
      inner_->ProcessInput(0, sample.Get(), 0);
      while (Take()) Raise(METransformHaveOutput);
      Raise(METransformNeedInput);
    }
    CoUninitialize();
  }

  bool Take() {
    MFT_OUTPUT_STREAM_INFO info = {};
    inner_->GetOutputStreamInfo(0, &info);
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> buffer;
    MFCreateSample(&sample);
    MFCreateMemoryBuffer(std::max<DWORD>(info.cbSize, 4'000'000), &buffer);
    sample->AddBuffer(buffer.Get());
    MFT_OUTPUT_DATA_BUFFER output = {0, sample.Get(), 0, nullptr};
    DWORD status = 0;
    if (FAILED(inner_->ProcessOutput(0, 1, &output, &status))) return false;
    BYTE* data = nullptr;
    DWORD size = 0;
    buffer->Lock(&data, nullptr, &size);
    std::vector<uint8_t> kept;
    for (const auto& unit : webrtc::H264::FindNaluIndices(std::span<const uint8_t>(data, size))) {
      const auto type = webrtc::H264::ParseNaluType(data[unit.payload_start_offset]);
      const bool header = type == webrtc::H264::kSps || type == webrtc::H264::kPps;
      if (header && described_) continue;
      kept.insert(kept.end(), data + unit.start_offset, data + unit.payload_start_offset + unit.payload_size);
    }
    described_ = true;
    memcpy(data, kept.data(), kept.size());
    buffer->Unlock();
    buffer->SetCurrentLength(static_cast<DWORD>(kept.size()));
    std::lock_guard lock(mutex_);
    ready_.push_back(sample);
    return true;
  }

  ComPtr<IMFTransform> inner_;
  ComPtr<IMFMediaEventQueue> events_;
  ComPtr<IMFAttributes> attributes_;
  int stuck_after_ = 0;
  bool closed_ = false;
  bool described_ = false;
  Change change_ = Change::kNone;
  std::mutex mutex_;
  std::mutex inner_mutex_;
  std::condition_variable wake_;
  std::deque<ComPtr<IMFSample>> waiting_;
  std::deque<ComPtr<IMFSample>> ready_;
  std::thread worker_;
};

class Viewer : public webrtc::EncodedImageCallback, public webrtc::DecodedImageCallback {
 public:
  Viewer(const webrtc::Environment& env, int width, int height)
      : decoder_(webrtc::CreateBuiltinVideoDecoderFactory()->Create(env, kFormat)) {
    webrtc::VideoDecoder::Settings settings;
    settings.set_codec_type(webrtc::kVideoCodecH264);
    settings.set_max_render_resolution({width, height});
    settings.set_number_of_cores(2);
    decoder_->Configure(settings);
    decoder_->RegisterDecodeCompleteCallback(this);
  }

  Result OnEncodedImage(const webrtc::EncodedImage& image, const webrtc::CodecSpecificInfo*) override {
    made++;
    bytes += image.size();
    in_order &= image.RtpTimestamp() > last_rtp_;
    last_rtp_ = image.RtpTimestamp();
    if (image._frameType == webrtc::VideoFrameType::kVideoFrameKey) {
      keys.push_back(image.RtpTimestamp());
      bool described = false;
      for (const auto& unit : webrtc::H264::FindNaluIndices(std::span<const uint8_t>(image.data(), image.size()))) {
        const auto type = webrtc::H264::ParseNaluType(image.data()[unit.payload_start_offset]);
        if (type == webrtc::H264::kSps) {
          described = true;
          profile = image.data()[unit.payload_start_offset + 1];
        }
      }
      all_described &= described;
    }
    rated &= image.qp_ >= 0;
    decoder_->Decode(image, 0);
    return Result(Result::OK, image.RtpTimestamp());
  }

  void OnFrameDropped(uint32_t, int, bool) override {}

  int32_t Decoded(webrtc::VideoFrame& frame) override {
    decoded++;
    // Each picture has its own brightness, taken from its time.
    const auto picture = frame.video_frame_buffer()->ToI420();
    const int expected = 40 + (frame.rtp_timestamp() / 1500) % 150;
    const int seen = picture->DataY()[picture->StrideY() * 20 + 20];
    right &= std::abs(seen - expected) < 12;
    return 0;
  }

  int made = 0;
  int decoded = 0;
  int64_t bytes = 0;
  bool in_order = true;
  bool all_described = true;
  bool rated = true;
  bool right = true;
  int profile = 0;
  std::vector<uint32_t> keys;

 private:
  uint32_t last_rtp_ = 0;
  std::unique_ptr<webrtc::VideoDecoder> decoder_;
};

webrtc::VideoCodec Codec(int width, int height) {
  webrtc::VideoCodec codec;
  codec.codecType = webrtc::kVideoCodecH264;
  codec.width = width;
  codec.height = height;
  codec.maxFramerate = 60;
  codec.startBitrate = 4000;
  codec.maxBitrate = 12000;
  codec.minBitrate = 100;
  codec.qpMax = 56;
  codec.active = true;
  codec.numberOfSimulcastStreams = 1;
  codec.simulcastStream[0].width = width;
  codec.simulcastStream[0].height = height;
  codec.simulcastStream[0].maxFramerate = 60;
  codec.simulcastStream[0].numberOfTemporalLayers = 1;
  codec.simulcastStream[0].maxBitrate = 12000;
  codec.simulcastStream[0].targetBitrate = 4000;
  codec.simulcastStream[0].minBitrate = 100;
  codec.simulcastStream[0].qpMax = 56;
  codec.simulcastStream[0].active = true;
  *codec.H264() = webrtc::VideoEncoder::GetDefaultH264Settings();
  return codec;
}

webrtc::VideoEncoder::RateControlParameters Rates(uint32_t bits) {
  webrtc::VideoBitrateAllocation allocation;
  allocation.SetBitrate(0, 0, bits);
  return webrtc::VideoEncoder::RateControlParameters(allocation, 60);
}

constexpr int kFrames = 90;

// Sends the pictures and asks for a key frame in the middle. Returns the average time of one in milliseconds, or -1 when it does not work.
double Send(webrtc::VideoEncoder& encoder, Viewer& viewer, int width, int height) {
  const webrtc::VideoCodec codec = Codec(width, height);
  const webrtc::VideoEncoder::Settings settings(webrtc::VideoEncoder::Capabilities(false), 2, 1200);
  encoder.RegisterEncodeCompleteCallback(&viewer);
  if (encoder.InitEncode(&codec, settings) != WEBRTC_VIDEO_CODEC_OK) return -1;
  encoder.SetRates(Rates(4'000'000));
  const auto start = std::chrono::steady_clock::now();
  for (int i = 1; i <= kFrames; i++) {
    const uint32_t rtp = i * 1500;
    const auto picture = webrtc::I420Buffer::Create(width, height);
    memset(picture->MutableDataY(), 40 + i % 150, picture->StrideY() * height);
    memset(picture->MutableDataU(), 128, picture->StrideU() * (height / 2));
    memset(picture->MutableDataV(), 128, picture->StrideV() * (height / 2));
    const auto frame = webrtc::VideoFrame::Builder().set_video_frame_buffer(picture).set_rtp_timestamp(rtp).set_timestamp_us(i * 16'667).build();
    const std::vector<webrtc::VideoFrameType> types{i == 1 || i == kFrames / 2 ? webrtc::VideoFrameType::kVideoFrameKey
                                                                              : webrtc::VideoFrameType::kVideoFrameDelta};
    if (i == 20) encoder.SetRates(Rates(8'000'000));
    const int result = encoder.Encode(frame, &types);
    if (result != WEBRTC_VIDEO_CODEC_OK && result != WEBRTC_VIDEO_CODEC_NO_OUTPUT) {
      std::printf("Picture %d: %d\n", i, result);
      return -1;
    }
  }
  return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / kFrames;
}

void CheckStream(webrtc::VideoEncoder& encoder, const webrtc::Environment& env, int least) {
  Viewer viewer(env, 1280, 720);
  const double time = Send(encoder, viewer, 1280, 720);
  std::printf("%s: %d made, %d shown, %zu key frames, profile %d, %.1f ms each\n", encoder.GetEncoderInfo().implementation_name.c_str(), viewer.made,
              viewer.decoded, viewer.keys.size(), viewer.profile, time);
  Check(time >= 0, "every picture is taken");
  Check(viewer.made >= least && viewer.decoded >= least, "the pictures come out and can be shown");
  Check(viewer.right && viewer.in_order, "each picture is the right one");
  Check(viewer.keys.size() >= 2 && viewer.all_described, "a key frame comes when asked for, with the description of the stream");
  Check(viewer.rated, "the quality is known");
  encoder.Release();
}

std::vector<satr::EncoderSource> Card(int stuck_after) {
  return {{"Fake card", [stuck_after](IMFTransform** transform) {
             ComPtr<IMFTransform> inner;
             const auto found = satr::FindEncoders(true);
             if (found.empty()) return E_FAIL;
             const HRESULT result = found.back().open(&inner);
             if (FAILED(result)) return result;
             ComPtr<FakeCard> card;
             Microsoft::WRL::MakeAndInitialize<FakeCard>(&card, inner.Get(), stuck_after);
             return card.CopyTo(transform);
           }}};
}

std::unique_ptr<webrtc::VideoEncoder> WithFallback(const webrtc::Environment& env, std::vector<satr::EncoderSource> sources) {
  // The encoders use the factory for as long as they live.
  static const auto factory = webrtc::CreateBuiltinVideoEncoderFactory();
  return webrtc::CreateVideoEncoderSoftwareFallbackWrapper(
      env, factory->Create(env, kFormat),
      std::make_unique<satr::HardwareH264Encoder>(std::move(sources), webrtc::H264Profile::kProfileMain), false);
}

}  // namespace

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  _putenv_s("SATR_VIDEO_ENCODER", "software");
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  MFStartup(MF_VERSION);
  const webrtc::Environment env = webrtc::EnvironmentFactory().Create();
  for (const auto& source : satr::FindEncoders(true)) std::printf("Found: %s\n", source.name.c_str());

  std::puts("-- Formats");
  {
    const auto encoders = webrtc::CreateBuiltinVideoEncoderFactory();
    const auto decoders = webrtc::CreateBuiltinVideoDecoderFactory();
    Check(encoders->Create(env, kFormat) && encoders->Create(env, kOther), "H.264 can be sent whatever the profile");
    Check(decoders->Create(env, kFormat) && decoders->Create(env, kOther), "H.264 can be shown whatever the profile");
    for (const char* name : {"VP8", "VP9", "AV1"}) {
      Check(encoders->Create(env, webrtc::SdpVideoFormat(name)) && decoders->Create(env, webrtc::SdpVideoFormat(name)), name);
    }
  }
  if (failures) return 1;
  std::puts("-- A card");
  {
    satr::HardwareH264Encoder encoder(Card(0), webrtc::H264Profile::kProfileMain);
    CheckStream(encoder, env, kFrames - 2);
    CheckStream(encoder, env, kFrames - 2);
  }
  std::puts("-- The encoder of Windows");
  {
    auto sources = satr::FindEncoders(true);
    satr::HardwareH264Encoder encoder({sources.back()}, webrtc::H264Profile::kProfileConstrainedBaseline);
    CheckStream(encoder, env, kFrames - 2);
  }
  std::puts("-- A card that gets stuck");
  {
    auto encoder = WithFallback(env, Card(30));
    CheckStream(*encoder, env, kFrames - 10);
  }
  std::puts("-- A busy card, then a free one");
  {
    auto sources = Card(0);
    sources.insert(sources.begin(), {"Busy card", [](IMFTransform**) { return MF_E_INSUFFICIENT_BUFFER; }});
    satr::HardwareH264Encoder encoder(std::move(sources), webrtc::H264Profile::kProfileMain);
    CheckStream(encoder, env, kFrames - 2);
  }
  std::puts("-- Only a busy card");
  {
    auto encoder = WithFallback(env, {{"Busy card", [](IMFTransform**) { return MF_E_INSUFFICIENT_BUFFER; }}});
    CheckStream(*encoder, env, kFrames - 2);
    Check(encoder->GetEncoderInfo().implementation_name.find("Busy") == std::string::npos, "the processor makes the pictures");
  }
  std::puts(failures ? "FAILED" : "PASSED");
  return failures ? 1 : 0;
}
