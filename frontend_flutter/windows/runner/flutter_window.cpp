#include "system_proxy.h"
#include "flutter_window.h"
#include <dwmapi.h>
#include <flutter/method_channel.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler_functions.h>
#include <cstdint>
#include <optional>
#include <variant>
#include "flutter/generated_plugin_registrant.h"
#include <flutter/standard_method_codec.h>
#include <Windows.h>
#include <winbase.h>
#define _CRT_SECURE_NO_WARNINGS

constexpr UINT kMsgApplyFullScreen = WM_APP + 0x47;

std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> mouseEvents;

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
    if (!Win32Window::OnCreate())
    {
        return false;
    }

    const RECT frame = GetClientArea();

    // The size here must match the window dimensions to avoid unnecessary surface
    // creation / destruction in the startup path.
    flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
        frame.right - frame.left, frame.bottom - frame.top, project_);
    // Ensure that basic setup of the controller was successful.
    if (!flutter_controller_->engine() || !flutter_controller_->view()) {
        return false;
    }
    RegisterPlugins(flutter_controller_->engine());

    //检查系统代理的MethodChannel
    const flutter::MethodChannel<> channel(
        flutter_controller_->engine()->messenger(), "com.github.pacalini.pica_comic/proxy",
        &flutter::StandardMethodCodec::GetInstance()
    );
    channel.SetMethodCallHandler(
      [](const flutter::MethodCall<>& call,const std::unique_ptr<flutter::MethodResult<>>& result) {
          result->Success(flutter::EncodableValue(system_proxy::Read()));
    });

    //监听鼠标侧键的EventChannel
    const auto channelName = "com.github.pacalini.pica_comic/mouse";
    flutter::EventChannel<> channel2(
        flutter_controller_->engine()->messenger(), channelName, 
        &flutter::StandardMethodCodec::GetInstance()
    );

    auto eventHandler = std::make_unique<
        flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
    [](
        const flutter::EncodableValue* arguments,
        std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events){
            mouseEvents = std::move(events);
            return nullptr;
    },
    [](const flutter::EncodableValue* arguments)
        -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
            mouseEvents = nullptr;
            return nullptr;
    });
    
    channel2.SetStreamHandler(std::move(eventHandler));

    const flutter::MethodChannel<> channel3(
        flutter_controller_->engine()->messenger(), "pica_comic/title_bar",
        &flutter::StandardMethodCodec::GetInstance()
    );
    channel3.SetMethodCallHandler(
        [this](const flutter::MethodCall<>& call, const std::unique_ptr<flutter::MethodResult<>>& result) {
            const auto* args = call.arguments();
            if (args == nullptr) {
                result->Error("INVALID_ARGUMENT", "Missing title bar color argument");
                return;
            }
            int64_t raw_value = 0;
            if (const auto* val64 = std::get_if<int64_t>(args)) {
                raw_value = *val64;
            } else if (const auto* val32 = std::get_if<int32_t>(args)) {
                raw_value = static_cast<int64_t>(*val32);
            } else {
                result->Error("INVALID_ARGUMENT", "Expected integer color value");
                return;
            }
            HWND hwnd = GetHandle();
            if (hwnd == nullptr) {
                result->Error("NO_WINDOW", "Window handle is unavailable");
                return;
            }
            auto value = static_cast<COLORREF>(raw_value);
            COLORREF color = RGB(GetRValue(value), GetGValue(value), GetBValue(value));
            DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR,
            &color, sizeof(color));
            RedrawWindow(hwnd, NULL, 0, RDW_FRAME | RDW_INVALIDATE | RDW_ALLCHILDREN);
            result->Success();
        });

    const flutter::MethodChannel<> channel4(
        flutter_controller_->engine()->messenger(), "pica_comic/full_screen",
        &flutter::StandardMethodCodec::GetInstance()
    );
    channel4.SetMethodCallHandler(
        [this](const flutter::MethodCall<>& call, const std::unique_ptr<flutter::MethodResult<>>& result) {
            if (call.method_name() == "get") {
                result->Success(flutter::EncodableValue(is_fullscreen_));
                return;
            }
            const auto* args = call.arguments();
            if (args == nullptr) {
                result->Error("INVALID_ARGUMENT", "Missing full screen argument");
                return;
            }
            const auto* enable = std::get_if<bool>(args);
            if (enable == nullptr) {
                result->Error("INVALID_ARGUMENT", "Expected boolean argument");
                return;
            }
            HWND hwnd = GetHandle();
            if (hwnd == nullptr) {
                result->Error("NO_WINDOW", "Window handle is unavailable");
                return;
            }
            pending_fullscreen_ = *enable;
            if (!fullscreen_queued_) {
                fullscreen_queued_ = true;
                PostMessage(hwnd, kMsgApplyFullScreen, 0, 0);
            }
            result->Success(flutter::EncodableValue(true));
        });
    
    SetChildContent(flutter_controller_->view()->GetNativeWindow());

    flutter_controller_->engine()->SetNextFrameCallback([&]() {
        //this->Show();
    });

    return true;
}

void FlutterWindow::ApplyFullScreen(HWND hwnd, bool enable) {
  if (hwnd == nullptr || !IsWindow(hwnd)) {
    return;
  }
  if (enable) {
    if (is_fullscreen_) {
      return;
    }
    saved_style_ = GetWindowLong(hwnd, GWL_STYLE);
    saved_placement_.length = sizeof(WINDOWPLACEMENT);
    has_saved_placement_ = GetWindowPlacement(hwnd, &saved_placement_) != 0;
    has_saved_rect_ = GetWindowRect(hwnd, &windowRect) != 0;
    is_fullscreen_ = true;
    const LONG fullscreen_style =
        (saved_style_ & ~(WS_OVERLAPPEDWINDOW | WS_MAXIMIZE)) | WS_POPUP | WS_VISIBLE;
    HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = { sizeof(mi) };
    SetWindowLong(hwnd, GWL_STYLE, fullscreen_style);
    if (GetMonitorInfoW(monitor, &mi)) {
      const RECT& rc = mi.rcMonitor;
      SetWindowPos(hwnd, HWND_TOP, rc.left, rc.top, rc.right - rc.left,
                   rc.bottom - rc.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    } else {
      int screenWidth = GetSystemMetrics(SM_CXSCREEN);
      int screenHeight = GetSystemMetrics(SM_CYSCREEN);
      SetWindowPos(hwnd, HWND_TOP, 0, 0, screenWidth, screenHeight,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    }
  } else {
    if (!is_fullscreen_) {
      return;
    }
    is_fullscreen_ = false;
    SetWindowLong(hwnd, GWL_STYLE, saved_style_ | WS_VISIBLE);
    if (has_saved_placement_) {
      SetWindowPlacement(hwnd, &saved_placement_);
      SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    } else if (has_saved_rect_) {
      SetWindowPos(hwnd, nullptr, windowRect.left, windowRect.top,
                   windowRect.right - windowRect.left,
                   windowRect.bottom - windowRect.top,
                   SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    } else {
      SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    }
  }
}

void FlutterWindow::OnDestroy() {
  mouseEvents.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void mouse_side_button_listener(unsigned int input)
{
    if(mouseEvents != nullptr)
    {
        mouseEvents->Success(static_cast<int>(input));
    }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kMsgApplyFullScreen) {
    fullscreen_queued_ = false;
    ApplyFullScreen(hwnd, pending_fullscreen_);
    return 0;
  }
  if (is_fullscreen_ && message == WM_NCCALCSIZE && wparam) {
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
    if (message == WM_PARENTNOTIFY && LOWORD(wparam) == WM_XBUTTONDOWN)
    {
        UINT button = GET_XBUTTON_WPARAM(wparam);
        if (button == XBUTTON1)
        {
            mouse_side_button_listener(0);
        }
        else if (button == XBUTTON2)
        {
            mouse_side_button_listener(1);
        }
    }
    if (flutter_controller_) {
        std::optional<LRESULT> result =
            flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
        if (result) {
          return *result;
        }
    }

    switch (message) {
      case WM_FONTCHANGE:
          if (flutter_controller_ && flutter_controller_->engine()) {
            flutter_controller_->engine()->ReloadSystemFonts();
          }
          break;
    }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}