#include <windows.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <cstdint>

using Microsoft::WRL::ComPtr;

namespace {
struct ComApartment {
  HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  ~ComApartment() {
    if (SUCCEEDED(status)) CoUninitialize();
  }
};
}  // namespace

// Called on a Dart worker isolate. The caller owns the returned CoTaskMem buffer.
extern "C" __declspec(dllexport) BYTE* DecodeWic(
    BYTE* bytes, UINT length, UINT* width, UINT* height) {
  if (!bytes || !length || !width || !height) return nullptr;
  *width = 0;
  *height = 0;
  // Declared before ComPtr locals so all COM interfaces release before CoUninitialize().
  ComApartment apartment;
  if (FAILED(apartment.status) && apartment.status != RPC_E_CHANGED_MODE)
    return nullptr;
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICFormatConverter> converter;
  UINT frameCount = 0;
  UINT w = 0;
  UINT h = 0;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(bytes, length)) ||
      FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr,
                 WICDecodeMetadataCacheOnDemand, &decoder)) ||
      FAILED(decoder->GetFrameCount(&frameCount)) ||
      frameCount == 0 ||
      FAILED(decoder->GetFrame(0, &frame)) ||
      FAILED(frame->GetSize(&w, &h)) ||
      w == 0 || h == 0 ||
      uint64_t(w) * uint64_t(h) > 48000000ULL ||
      uint64_t(w) > UINT32_MAX / 4ULL ||
      FAILED(factory->CreateFormatConverter(&converter)) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA,
                    WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)))
    return nullptr;
  const uint64_t totalBytes = uint64_t(w) * uint64_t(h) * 4ULL;
  if (totalBytes == 0 || totalBytes > UINT32_MAX) return nullptr;
  const UINT stride = w * 4;
  const UINT size = static_cast<UINT>(totalBytes);
  auto* pixels = static_cast<BYTE*>(CoTaskMemAlloc(size));
  if (!pixels) return nullptr;
  if (FAILED(converter->CopyPixels(nullptr, stride, size, pixels))) {
    CoTaskMemFree(pixels);
    return nullptr;
  }
  *width = w;
  *height = h;
  return pixels;
}

extern "C" __declspec(dllexport) void ReleaseWic(BYTE* data) {
  CoTaskMemFree(data);
}
