// Takes the place of the file with the same name in the wrapper, which needs a change that this WebRTC does not have.
// Here WebRTC itself gives the microphone to the sources that are for it, and keeps it away from the sound of the
// computer: see is_external_source() in wrapper.patch.
#ifndef INTERNAL_CUSTOM_AUDIO_TRANSPORT_STATE_H_
#define INTERNAL_CUSTOM_AUDIO_TRANSPORT_STATE_H_

#include <algorithm>
#include <memory>
#include <vector>

#include "api/ref_count.h"
#include "call/audio_sender.h"
#include "rtc_base/synchronization/mutex.h"
#include "rtc_base/thread_annotations.h"

namespace webrtc {

class CustomAudioTransportImpl {
 public:
  void AddAudioSender(AudioSender*) {}
  void RemoveAudioSender(AudioSender*) {}
};

class CustomAudioTransportFactory : public RefCountInterface {
 public:
  CustomAudioTransportImpl* audio_transport_impl() { return &transport_; }

 private:
  CustomAudioTransportImpl transport_;
};

}  // namespace webrtc

#endif  // INTERNAL_CUSTOM_AUDIO_TRANSPORT_STATE_H_
