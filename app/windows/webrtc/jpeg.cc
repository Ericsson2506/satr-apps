// Pictures of screens and windows to choose from. Windows makes them, so no JPEG library is needed.
#include <windows.h>

#include <objidl.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <vector>

#include "internal/jpeg_util.h"

using Microsoft::WRL::ComPtr;

namespace libwebrtc {

// The pixels are blue, green and red, and with four planes also an unused byte.
std::vector<unsigned char> EncodeRGBToJpeg(const unsigned char* data, int width, int height, int color_planes, int quality) {
  std::vector<unsigned char> result;
  const bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
  {
    const UINT stride = width * color_planes;
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICBitmap> bitmap;
    ComPtr<IWICBitmapSource> pixels;
    ComPtr<IStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    ComPtr<IPropertyBag2> options;
    wchar_t name[] = L"ImageQuality";
    PROPBAG2 option = {};
    option.pstrName = name;
    VARIANT value;
    VariantInit(&value);
    value.vt = VT_R4;
    value.fltVal = quality / 100.f;
    STATSTG size = {};
    if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) &&
        SUCCEEDED(factory->CreateBitmapFromMemory(width, height, color_planes == 4 ? GUID_WICPixelFormat32bppBGR : GUID_WICPixelFormat24bppBGR, stride,
                                                  stride * height, const_cast<BYTE*>(data), &bitmap)) &&
        SUCCEEDED(WICConvertBitmapSource(GUID_WICPixelFormat24bppBGR, bitmap.Get(), &pixels)) &&
        SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
        SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &encoder)) &&
        SUCCEEDED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) && SUCCEEDED(encoder->CreateNewFrame(&frame, &options)) &&
        SUCCEEDED(options->Write(1, &option, &value)) && SUCCEEDED(frame->Initialize(options.Get())) &&
        SUCCEEDED(frame->WriteSource(pixels.Get(), nullptr)) && SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit()) &&
        SUCCEEDED(stream->Stat(&size, STATFLAG_NONAME)) && SUCCEEDED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) {
      result.resize(size.cbSize.LowPart);
      ULONG read = 0;
      stream->Read(result.data(), size.cbSize.LowPart, &read);
      result.resize(read);
    }
  }
  if (com) CoUninitialize();
  return result;
}

}  // namespace libwebrtc
