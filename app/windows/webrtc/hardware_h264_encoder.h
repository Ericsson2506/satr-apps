// Makes H.264 on the graphics card through Media Foundation, which works the same for NVIDIA, AMD and Intel.
#ifndef SATR_HARDWARE_H264_ENCODER_H_
#define SATR_HARDWARE_H264_ENCODER_H_

#include <windows.h>

#include <codecapi.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mftransform.h>
#include <strmif.h>
#include <wrl/client.h>

#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "api/video/video_frame.h"
#include "api/video_codecs/h264_profile_level_id.h"
#include "api/video_codecs/video_codec.h"
#include "api/video_codecs/video_encoder.h"
#include "common_video/h264/h264_bitstream_parser.h"

namespace satr {

// An encoder of the system, not started yet.
struct EncoderSource {
  std::string name;
  std::function<HRESULT(IMFTransform**)> open;
};

// The graphics cards that make H.264, the best first. The one Microsoft makes on the processor is only for tests.
std::vector<EncoderSource> FindEncoders(bool with_software);

// Every failure asks WebRTC for the software encoder, so a missing or busy card never ends a stream.
class HardwareH264Encoder : public webrtc::VideoEncoder {
 public:
  HardwareH264Encoder(std::vector<EncoderSource> sources, webrtc::H264Profile profile);
  ~HardwareH264Encoder() override;

  int InitEncode(const webrtc::VideoCodec* codec, const Settings& settings) override;
  int32_t RegisterEncodeCompleteCallback(webrtc::EncodedImageCallback* callback) override;
  int32_t Release() override;
  int32_t Encode(const webrtc::VideoFrame& frame, const std::vector<webrtc::VideoFrameType>* types) override;
  void SetRates(const RateControlParameters& parameters) override;
  EncoderInfo GetEncoderInfo() const override;

 private:
  struct Pending {
    uint32_t rtp = 0;
    int64_t ntp_ms = 0;
    int64_t capture_ms = 0;
  };

  HRESULT Start(const EncoderSource& source);
  void Close();
  void Set(const GUID& setting, ULONG value);
  void SetFlag(const GUID& setting, bool value);
  void SetModes();
  HRESULT SetOutputType();
  HRESULT SetInputType();
  HRESULT Feed(const webrtc::VideoFrame& frame);
  // Handles one event of a card. S_FALSE when there is none.
  HRESULT HandleEvent();
  // Takes one finished picture. MF_E_TRANSFORM_NEED_MORE_INPUT when there is none.
  HRESULT TakeOutput();
  void Deliver(IMFSample* sample);
  void Wait();

  const std::vector<EncoderSource> sources_;
  const webrtc::H264Profile profile_;
  std::string name_ = "Media Foundation";
  webrtc::EncodedImageCallback* callback_ = nullptr;

  int width_ = 0;
  int height_ = 0;
  uint32_t fps_ = 30;
  uint32_t bitrate_ = 0;

  bool com_ = false;
  bool media_foundation_ = false;
  HANDLE timer_ = nullptr;
  Microsoft::WRL::ComPtr<IMFTransform> transform_;
  Microsoft::WRL::ComPtr<IMFMediaEventGenerator> events_;
  Microsoft::WRL::ComPtr<ICodecAPI> settings_;
  DWORD input_ = 0;
  DWORD output_ = 0;

  // A card asks for pictures and announces finished ones by events.
  int wanted_ = 0;
  LONGLONG last_time_ = 0;
  std::map<LONGLONG, Pending> pending_;
  std::vector<uint8_t> headers_;
  webrtc::H264BitstreamParser parser_;
};

}  // namespace satr

#endif  // SATR_HARDWARE_H264_ENCODER_H_
