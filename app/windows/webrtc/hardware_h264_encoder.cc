#include "hardware_h264_encoder.h"

#include <mferror.h>

#include <algorithm>
#include <cstdio>
#include <iterator>
#include <span>
#include <utility>

#include "api/video/encoded_image.h"
#include "api/video/i420_buffer.h"
#include "common_video/h264/h264_common.h"
#include "modules/video_coding/include/video_codec_interface.h"
#include "modules/video_coding/include/video_error_codes.h"
#include "rtc_base/logging.h"
#include "third_party/libyuv/include/libyuv/convert_from.h"

using Microsoft::WRL::ComPtr;

namespace satr {
namespace {

// A card that does not answer for so long is stuck, for example after its driver was restarted.
constexpr ULONGLONG kStuckMs = 1000;
// The next picture would push this one out too, but that adds a whole frame of delay.
constexpr ULONGLONG kOutputMs = 12;
// More pictures inside than any card keeps in the low latency mode.
constexpr size_t kMaxPending = 30;
// Key frames are made when the server asks for them.
constexpr ULONG kKeyFrameEvery = 3000;

std::string Hex(HRESULT result) {
  char text[16];
  std::snprintf(text, sizeof(text), "0x%08lX", static_cast<unsigned long>(result));
  return text;
}

std::string ToUtf8(const wchar_t* text) {
  const int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return {};
  std::string result(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, result.data(), size, nullptr, nullptr);
  return result;
}

UINT32 ProfileOf(webrtc::H264Profile profile) {
  switch (profile) {
    case webrtc::H264Profile::kProfileMain:
      return eAVEncH264VProfile_Main;
    case webrtc::H264Profile::kProfileConstrainedHigh:
    case webrtc::H264Profile::kProfileHigh:
      return eAVEncH264VProfile_High;
    default:
      // Without the rarely used tools, which no card has, this is Constrained Baseline.
      return eAVEncH264VProfile_Base;
  }
}

}  // namespace

std::vector<EncoderSource> FindEncoders(bool with_software) {
  std::vector<EncoderSource> found;
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return found;
  const MFT_REGISTER_TYPE_INFO input = {MFMediaType_Video, MFVideoFormat_NV12};
  const MFT_REGISTER_TYPE_INFO output = {MFMediaType_Video, MFVideoFormat_H264};
  const auto add = [&](UINT32 kind) {
    IMFActivate** list = nullptr;
    UINT32 count = 0;
    if (FAILED(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, kind | MFT_ENUM_FLAG_SORTANDFILTER, &input, &output, &list, &count))) return;
    for (UINT32 i = 0; i < count; i++) {
      ComPtr<IMFActivate> activate;
      activate.Attach(list[i]);
      std::string name = "unknown";
      wchar_t* text = nullptr;
      UINT32 length = 0;
      if (SUCCEEDED(activate->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute, &text, &length))) {
        name = ToUtf8(text);
        CoTaskMemFree(text);
      }
      found.push_back({name, [activate](IMFTransform** transform) { return activate->ActivateObject(IID_PPV_ARGS(transform)); }});
    }
    CoTaskMemFree(list);
  };
  add(MFT_ENUM_FLAG_HARDWARE);
  if (with_software) add(MFT_ENUM_FLAG_SYNCMFT);
  MFShutdown();
  return found;
}

HardwareH264Encoder::HardwareH264Encoder(std::vector<EncoderSource> sources, webrtc::H264Profile profile)
    : sources_(std::move(sources)), profile_(profile) {}

HardwareH264Encoder::~HardwareH264Encoder() { Release(); }

int HardwareH264Encoder::InitEncode(const webrtc::VideoCodec* codec, const Settings&) {
  if (!codec || codec->codecType != webrtc::kVideoCodecH264) return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;
  Release();
  // The colours are stored for every second pixel.
  if (codec->numberOfSimulcastStreams > 1 || codec->width % 2 || codec->height % 2) return WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE;

  width_ = codec->width;
  height_ = codec->height;
  fps_ = codec->maxFramerate ? codec->maxFramerate : 30;
  bitrate_ = std::max(codec->startBitrate, 100u) * 1000;

  // The thread may already use COM in another way, which is fine.
  com_ = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
  media_foundation_ = SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_LITE));
  timer_ = CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS);
  if (media_foundation_) {
    // A laptop can have two cards, and the first one may refuse this size or be busy.
    for (const EncoderSource& source : sources_) {
      const HRESULT result = Start(source);
      if (SUCCEEDED(result)) {
        name_ = source.name;
        RTC_LOG(LS_INFO) << "H.264 on the graphics card: " << name_ << ", " << width_ << "x" << height_ << " at " << fps_;
        return WEBRTC_VIDEO_CODEC_OK;
      }
      RTC_LOG(LS_WARNING) << source.name << " refused " << width_ << "x" << height_ << ": " << Hex(result);
      Close();
    }
  }
  Release();
  return WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE;
}

HRESULT HardwareH264Encoder::Start(const EncoderSource& source) {
  HRESULT result = source.open(&transform_);
  if (FAILED(result)) return result;

  ComPtr<IMFAttributes> attributes;
  if (SUCCEEDED(transform_->GetAttributes(&attributes)) && attributes) {
    if (MFGetAttributeUINT32(attributes.Get(), MF_TRANSFORM_ASYNC, FALSE)) {
      result = attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
      if (SUCCEEDED(result)) result = transform_.As(&events_);
      if (FAILED(result)) return result;
    }
    attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
  }
  transform_.As(&settings_);

  // Not every encoder tells the numbers of its streams. Then they start from zero.
  if (FAILED(transform_->GetStreamIDs(1, &input_, 1, &output_))) input_ = output_ = 0;

  // Some encoders read the modes only before the formats, others only after them.
  SetModes();
  result = SetOutputType();
  if (SUCCEEDED(result)) result = SetInputType();
  if (FAILED(result)) return result;
  SetModes();

  result = transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  if (SUCCEEDED(result)) result = transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  return result;
}

void HardwareH264Encoder::Set(const GUID& setting, ULONG value) {
  if (!settings_) return;
  VARIANT variant;
  VariantInit(&variant);
  variant.vt = VT_UI4;
  variant.ulVal = value;
  settings_->SetValue(&setting, &variant);
}

void HardwareH264Encoder::SetFlag(const GUID& setting, bool value) {
  if (!settings_) return;
  VARIANT variant;
  VariantInit(&variant);
  variant.vt = VT_BOOL;
  variant.boolVal = value ? VARIANT_TRUE : VARIANT_FALSE;
  settings_->SetValue(&setting, &variant);
}

void HardwareH264Encoder::SetModes() {
  Set(CODECAPI_AVEncCommonRateControlMode, eAVEncCommonRateControlMode_CBR);
  Set(CODECAPI_AVEncCommonMeanBitRate, bitrate_);
  SetFlag(CODECAPI_AVLowLatencyMode, true);
  Set(CODECAPI_AVEncMPVGOPSize, kKeyFrameEvery);
  // Browsers cannot show pictures that come in another order than they were taken.
  Set(CODECAPI_AVEncMPVDefaultBPictureCount, 0);
}

HRESULT HardwareH264Encoder::SetOutputType() {
  ComPtr<IMFMediaType> type;
  HRESULT result = MFCreateMediaType(&type);
  if (FAILED(result)) return result;
  type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
  type->SetUINT32(MF_MT_AVG_BITRATE, bitrate_);
  type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  type->SetUINT32(MF_MT_MPEG2_PROFILE, ProfileOf(profile_));
  MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, width_, height_);
  MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, fps_, 1);
  MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  return transform_->SetOutputType(output_, type.Get(), 0);
}

HRESULT HardwareH264Encoder::SetInputType() {
  ComPtr<IMFMediaType> type;
  HRESULT result = MFCreateMediaType(&type);
  if (FAILED(result)) return result;
  type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
  type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, width_, height_);
  MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, fps_, 1);
  MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  return transform_->SetInputType(input_, type.Get(), 0);
}

int32_t HardwareH264Encoder::RegisterEncodeCompleteCallback(webrtc::EncodedImageCallback* callback) {
  callback_ = callback;
  return WEBRTC_VIDEO_CODEC_OK;
}

void HardwareH264Encoder::Close() {
  if (transform_) {
    transform_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
    transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    // Cards allow only a few encoders at once, so this one is given back now.
    ComPtr<IMFShutdown> shutdown;
    if (SUCCEEDED(transform_.As(&shutdown))) shutdown->Shutdown();
  }
  settings_.Reset();
  events_.Reset();
  transform_.Reset();
  wanted_ = 0;
  last_time_ = 0;
  pending_.clear();
  headers_.clear();
}

int32_t HardwareH264Encoder::Release() {
  Close();
  if (timer_) CloseHandle(std::exchange(timer_, nullptr));
  if (std::exchange(media_foundation_, false)) MFShutdown();
  if (std::exchange(com_, false)) CoUninitialize();
  return WEBRTC_VIDEO_CODEC_OK;
}

void HardwareH264Encoder::Wait() {
  LARGE_INTEGER half_millisecond;
  half_millisecond.QuadPart = -5000;
  if (timer_ && SetWaitableTimer(timer_, &half_millisecond, 0, nullptr, nullptr, FALSE)) {
    WaitForSingleObject(timer_, 10);
  } else {
    Sleep(1);
  }
}

int32_t HardwareH264Encoder::Encode(const webrtc::VideoFrame& frame, const std::vector<webrtc::VideoFrameType>* types) {
  if (!transform_ || !callback_) return WEBRTC_VIDEO_CODEC_UNINITIALIZED;
  if (types && std::find(types->begin(), types->end(), webrtc::VideoFrameType::kVideoFrameKey) != types->end()) {
    Set(CODECAPI_AVEncVideoForceKeyFrame, 1);
  }

  HRESULT result = S_OK;
  if (events_) {
    for (const ULONGLONG start = GetTickCount64(); SUCCEEDED(result) && wanted_ == 0;) {
      result = HandleEvent();
      if (result == S_FALSE) {
        if (GetTickCount64() - start > kStuckMs) result = MF_E_NOTACCEPTING;
        else Wait();
      }
    }
    if (SUCCEEDED(result)) {
      wanted_--;
      result = Feed(frame);
    }
    for (const ULONGLONG start = GetTickCount64(); SUCCEEDED(result) && !pending_.empty();) {
      result = HandleEvent();
      if (result == S_FALSE) {
        if (GetTickCount64() - start >= kOutputMs) break;
        Wait();
      }
    }
  } else {
    result = Feed(frame);
    while (SUCCEEDED(result)) result = TakeOutput();
    if (result == MF_E_TRANSFORM_NEED_MORE_INPUT) result = S_OK;
  }
  if (SUCCEEDED(result) && pending_.size() > kMaxPending) result = MF_E_TRANSFORM_STREAM_CHANGE;
  if (SUCCEEDED(result)) return WEBRTC_VIDEO_CODEC_OK;

  RTC_LOG(LS_ERROR) << name_ << " stopped: " << Hex(result) << ". The processor takes over.";
  return WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE;
}

HRESULT HardwareH264Encoder::Feed(const webrtc::VideoFrame& frame) {
  if (frame.width() != width_ || frame.height() != height_) return E_INVALIDARG;
  const auto picture = frame.video_frame_buffer()->ToI420();
  if (!picture) return E_FAIL;

  const DWORD size = width_ * height_ * 3 / 2;
  ComPtr<IMFMediaBuffer> buffer;
  HRESULT result = MFCreateAlignedMemoryBuffer(size, MF_64_BYTE_ALIGNMENT, &buffer);
  if (FAILED(result)) return result;
  BYTE* data = nullptr;
  result = buffer->Lock(&data, nullptr, nullptr);
  if (FAILED(result)) return result;
  libyuv::I420ToNV12(picture->DataY(), picture->StrideY(), picture->DataU(), picture->StrideU(), picture->DataV(), picture->StrideV(), data, width_,
                     data + width_ * height_, width_, width_, height_);
  buffer->Unlock();
  buffer->SetCurrentLength(size);

  ComPtr<IMFSample> sample;
  result = MFCreateSample(&sample);
  if (FAILED(result)) return result;
  sample->AddBuffer(buffer.Get());
  // Each picture is found again by its time, so two never have the same.
  last_time_ = std::max<LONGLONG>(frame.timestamp_us() * 10, last_time_ + 1);
  sample->SetSampleTime(last_time_);
  sample->SetSampleDuration(10'000'000 / fps_);

  result = transform_->ProcessInput(input_, sample.Get(), 0);
  if (SUCCEEDED(result)) pending_[last_time_] = {frame.rtp_timestamp(), frame.ntp_time_ms(), frame.render_time_ms()};
  return result;
}

HRESULT HardwareH264Encoder::HandleEvent() {
  ComPtr<IMFMediaEvent> event;
  HRESULT result = events_->GetEvent(MF_EVENT_FLAG_NO_WAIT, &event);
  if (result == MF_E_NO_EVENTS_AVAILABLE) return S_FALSE;
  if (FAILED(result)) return result;
  MediaEventType type = MEUnknown;
  event->GetType(&type);
  if (type == METransformNeedInput) {
    wanted_++;
  } else if (type == METransformHaveOutput) {
    result = TakeOutput();
    return result == MF_E_TRANSFORM_NEED_MORE_INPUT ? S_OK : result;
  } else if (type == MEError) {
    HRESULT status = E_FAIL;
    event->GetStatus(&status);
    return FAILED(status) ? status : E_FAIL;
  }
  return S_OK;
}

HRESULT HardwareH264Encoder::TakeOutput() {
  MFT_OUTPUT_STREAM_INFO info = {};
  HRESULT result = transform_->GetOutputStreamInfo(output_, &info);
  if (FAILED(result)) return result;

  ComPtr<IMFSample> sample;
  if (!(info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
    ComPtr<IMFMediaBuffer> buffer;
    result = MFCreateMemoryBuffer(std::max<DWORD>(info.cbSize, width_ * height_ * 3 / 2), &buffer);
    if (SUCCEEDED(result)) result = MFCreateSample(&sample);
    if (FAILED(result)) return result;
    sample->AddBuffer(buffer.Get());
  }
  MFT_OUTPUT_DATA_BUFFER output = {output_, sample.Get(), 0, nullptr};
  DWORD status = 0;
  result = transform_->ProcessOutput(0, 1, &output, &status);
  if (output.pEvents) output.pEvents->Release();
  // Given by the card, so it is ours to let go.
  if (output.pSample && output.pSample != sample.Get()) sample.Attach(output.pSample);

  if (result == MF_E_TRANSFORM_STREAM_CHANGE) {
    // Cards of Intel and AMD first tell their exact format, and want it confirmed.
    ComPtr<IMFMediaType> type;
    result = transform_->GetOutputAvailableType(output_, 0, &type);
    if (SUCCEEDED(result)) result = transform_->SetOutputType(output_, type.Get(), 0);
    return result;
  }
  if (FAILED(result)) return result;
  if (sample) Deliver(sample.Get());
  return S_OK;
}

void HardwareH264Encoder::Deliver(IMFSample* sample) {
  ComPtr<IMFMediaBuffer> buffer;
  BYTE* data = nullptr;
  DWORD size = 0;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || FAILED(buffer->Lock(&data, nullptr, &size))) return;

  Pending picture;
  LONGLONG time = 0;
  auto found = SUCCEEDED(sample->GetSampleTime(&time)) ? pending_.find(time) : pending_.end();
  if (found == pending_.end()) found = pending_.begin();
  if (found != pending_.end()) {
    picture = found->second;
    // The older ones were left out by the encoder.
    pending_.erase(pending_.begin(), std::next(found));
  }

  const std::span<const uint8_t> bytes(data, size);
  bool key = false;
  bool has_headers = false;
  std::vector<uint8_t> headers;
  for (const webrtc::H264::NaluIndex& unit : webrtc::H264::FindNaluIndices(bytes)) {
    const auto type = webrtc::H264::ParseNaluType(data[unit.payload_start_offset]);
    key |= type == webrtc::H264::kIdr;
    has_headers |= type == webrtc::H264::kSps;
    if (type == webrtc::H264::kSps || type == webrtc::H264::kPps) {
      headers.insert(headers.end(), data + unit.start_offset, data + unit.payload_start_offset + unit.payload_size);
    }
  }
  if (has_headers) headers_ = headers;
  if (key && !has_headers && headers_.empty()) {
    // Some encoders give the description of the stream only here.
    ComPtr<IMFMediaType> type;
    UINT32 length = 0;
    if (SUCCEEDED(transform_->GetOutputCurrentType(output_, &type)) && SUCCEEDED(type->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &length))) {
      headers_.resize(length);
      type->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, headers_.data(), length, nullptr);
    }
  }
  // Somebody who starts to watch at this picture needs the description too.
  std::vector<uint8_t> complete;
  if (key && !has_headers) complete = headers_;
  complete.insert(complete.end(), bytes.begin(), bytes.end());
  buffer->Unlock();
  if (size == 0) return;

  webrtc::EncodedImage image;
  image.SetEncodedData(webrtc::EncodedImageBuffer::Create(complete.data(), complete.size()));
  image._encodedWidth = width_;
  image._encodedHeight = height_;
  image.SetRtpTimestamp(picture.rtp);
  image.ntp_time_ms_ = picture.ntp_ms;
  image.capture_time_ms_ = picture.capture_ms;
  image._frameType = key ? webrtc::VideoFrameType::kVideoFrameKey : webrtc::VideoFrameType::kVideoFrameDelta;
  parser_.ParseBitstream(complete);
  image.qp_ = parser_.GetLastSliceQp().value_or(-1);

  webrtc::CodecSpecificInfo info;
  info.codecType = webrtc::kVideoCodecH264;
  info.codecSpecific.H264.packetization_mode = webrtc::H264PacketizationMode::NonInterleaved;
  info.codecSpecific.H264.temporal_idx = webrtc::kNoTemporalIdx;
  info.codecSpecific.H264.base_layer_sync = false;
  info.codecSpecific.H264.idr_frame = key;
  callback_->OnEncodedImage(image, &info);
}

void HardwareH264Encoder::SetRates(const RateControlParameters& parameters) {
  const uint32_t bitrate = parameters.bitrate.get_sum_bps();
  if (!transform_ || bitrate == 0 || bitrate == bitrate_) return;
  bitrate_ = bitrate;
  Set(CODECAPI_AVEncCommonMeanBitRate, bitrate_);
}

webrtc::VideoEncoder::EncoderInfo HardwareH264Encoder::GetEncoderInfo() const {
  EncoderInfo info;
  info.implementation_name = name_;
  info.is_hardware_accelerated = true;
  info.supports_native_handle = false;
  info.supports_simulcast = false;
  info.requested_resolution_alignment = 2;
  // The usual limits, 24 and 37, make a fast picture small and almost never let it grow back.
  info.scaling_settings = ScalingSettings(30, 42);
  return info;
}

}  // namespace satr
