import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'device.dart';
import 'share.dart';

class CameraException implements Exception {
  const CameraException(this.message);
  final String message;
}

/// Stands for the microphone that the system uses by default.
const defaultMicrophone = '';
const noMicrophone = 'none';

/// A phone has a front and a back camera, whatever their number. A computer has names.
const phoneCameras = {'user': 'Przednia', 'environment': 'Tylna'};

/// Ids with names. Windows can give the same name twice, but not the same id.
Future<Map<String, String>> _devices(String kind) async => {
  for (final device in await Helper.enumerateDevices(kind))
    if (device.deviceId.isNotEmpty) device.deviceId: device.label.isEmpty ? 'Bez nazwy' : device.label,
};

Future<Map<String, String>> listCameras() async => isComputer ? await _devices('videoinput') : phoneCameras;

/// Only a computer lets the person choose. A phone takes the one that is plugged in, or its own.
Future<Map<String, String>> listMicrophones() async => isComputer ? await _devices('audioinput') : const {};

/// Opens the camera, with the [microphone] when it can be used.
Future<MediaStream> openCamera({required String camera, required String microphone, required int height, required int fps}) async {
  var sound = microphone != noMicrophone;
  if (isComputer) {
    sound = sound && (await listMicrophones()).isNotEmpty;
  } else {
    final allowed = await askForCamera(sound: sound);
    if (!allowed.camera) throw const CameraException('Android nie pozwala SATR używać kamery. Zezwól na nią w ustawieniach aplikacji i spróbuj ponownie.');
    sound = allowed.sound;
    if (sound) await useMicrophone();
  }
  const failed = CameraException('Nie udało się włączyć kamery. Zamknij inne programy, które jej używają, i spróbuj ponownie.');
  final MediaStream media;
  try {
    media = await navigator.mediaDevices.getUserMedia({
      'video': {
        if (isComputer)
          'optional': [
            {'sourceId': camera},
          ]
        else
          'facingMode': camera,
        'width': height * 16 ~/ 9,
        'height': height,
        'frameRate': fps,
      },
      'audio': !sound
          ? false
          : microphone == defaultMicrophone
          ? true
          : {
              'optional': [
                {'sourceId': microphone},
              ],
            },
    });
  } on Object catch (_) {
    throw failed;
  }
  if (media.getVideoTracks().isEmpty) {
    await releaseMedia(media);
    throw failed;
  }
  return media;
}

/// Changes between the front and the back camera of a phone, also during a stream.
Future<bool> flipCamera(MediaStream media) async {
  try {
    return await Helper.switchCamera(media.getVideoTracks().first);
  } on PlatformException {
    return false;
  }
}
