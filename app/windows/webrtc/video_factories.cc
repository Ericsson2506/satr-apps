// The video formats of the app. The static WebRTC leaves these two functions to those who link it.
#include <cstdlib>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "absl/strings/match.h"
#include "api/environment/environment.h"
#include "api/video_codecs/builtin_video_decoder_factory.h"
#include "api/video_codecs/builtin_video_encoder_factory.h"
#include "api/video_codecs/h264_profile_level_id.h"
#include "api/video_codecs/video_decoder_factory_template.h"
#include "api/video_codecs/video_decoder_factory_template_dav1d_adapter.h"
#include "api/video_codecs/video_decoder_factory_template_libvpx_vp8_adapter.h"
#include "api/video_codecs/video_decoder_factory_template_libvpx_vp9_adapter.h"
#include "api/video_codecs/video_decoder_factory_template_open_h264_adapter.h"
#include "api/video_codecs/video_encoder_factory_template.h"
#include "api/video_codecs/video_encoder_factory_template_libaom_av1_adapter.h"
#include "api/video_codecs/video_encoder_factory_template_libvpx_vp8_adapter.h"
#include "api/video_codecs/video_encoder_factory_template_libvpx_vp9_adapter.h"
#include "api/video_codecs/video_encoder_factory_template_open_h264_adapter.h"
#include "api/video_codecs/video_encoder_software_fallback_wrapper.h"
#include "hardware_h264_encoder.h"
#include "media/engine/simulcast_encoder_adapter.h"

namespace {

using SoftwareEncoders = webrtc::VideoEncoderFactoryTemplate<webrtc::LibvpxVp8EncoderTemplateAdapter, webrtc::OpenH264EncoderTemplateAdapter,
                                                             webrtc::LibaomAv1EncoderTemplateAdapter, webrtc::LibvpxVp9EncoderTemplateAdapter>;
using SoftwareDecoders = webrtc::VideoDecoderFactoryTemplate<webrtc::LibvpxVp8DecoderTemplateAdapter, webrtc::LibvpxVp9DecoderTemplateAdapter,
                                                             webrtc::OpenH264DecoderTemplateAdapter, webrtc::Dav1dDecoderTemplateAdapter>;

// "software" leaves the graphics card alone. "test" also takes the encoder of Windows, for machines without a card.
std::string Choice() {
  char text[16] = {};
  size_t size = 0;
  return getenv_s(&size, text, sizeof(text), "SATR_VIDEO_ENCODER") == 0 ? text : "";
}

class EncoderFactory : public webrtc::VideoEncoderFactory {
 public:
  EncoderFactory() {
    const std::string choice = Choice();
    if (choice != "software") hardware_ = satr::FindEncoders(choice == "test");
  }

  std::vector<webrtc::SdpVideoFormat> GetSupportedFormats() const override { return software_.GetSupportedFormats(); }

  CodecSupport QueryCodecSupport(const webrtc::SdpVideoFormat& format, std::optional<std::string> scalability_mode,
                                 std::optional<webrtc::Resolution> resolution) const override {
    return software_.QueryCodecSupport(format, scalability_mode, resolution);
  }

  std::unique_ptr<webrtc::VideoEncoder> Create(const webrtc::Environment& env, const webrtc::SdpVideoFormat& format) override {
    if (!format.IsCodecInList(software_.GetSupportedFormats())) return nullptr;
    auto software = std::make_unique<webrtc::SimulcastEncoderAdapter>(env, &software_, nullptr, format);
    if (hardware_.empty() || !absl::EqualsIgnoreCase(format.name, "H264")) return software;
    const auto level = webrtc::ParseSdpForH264ProfileLevelId(format.parameters);
    return webrtc::CreateVideoEncoderSoftwareFallbackWrapper(
        env, std::move(software),
        std::make_unique<satr::HardwareH264Encoder>(hardware_, level ? level->profile : webrtc::H264Profile::kProfileConstrainedBaseline), false);
  }

 private:
  SoftwareEncoders software_;
  std::vector<satr::EncoderSource> hardware_;
};

// The template takes only a format that is the same to the letter, but a server may name another level or more parameters.
class DecoderFactory : public webrtc::VideoDecoderFactory {
 public:
  std::vector<webrtc::SdpVideoFormat> GetSupportedFormats() const override { return software_.GetSupportedFormats(); }

  CodecSupport QueryCodecSupport(const webrtc::SdpVideoFormat& format, bool reference_scaling,
                                 std::optional<webrtc::Resolution> resolution) const override {
    return software_.QueryCodecSupport(Known(format), reference_scaling, resolution);
  }

  std::unique_ptr<webrtc::VideoDecoder> Create(const webrtc::Environment& env, const webrtc::SdpVideoFormat& format) override {
    return software_.Create(env, Known(format));
  }

 private:
  webrtc::SdpVideoFormat Known(const webrtc::SdpVideoFormat& format) const {
    return webrtc::FuzzyMatchSdpVideoFormat(software_.GetSupportedFormats(), format).value_or(format);
  }

  SoftwareDecoders software_;
};

}  // namespace

namespace webrtc {

std::unique_ptr<VideoEncoderFactory> CreateBuiltinVideoEncoderFactory() { return std::make_unique<EncoderFactory>(); }

std::unique_ptr<VideoDecoderFactory> CreateBuiltinVideoDecoderFactory() { return std::make_unique<DecoderFactory>(); }

}  // namespace webrtc
