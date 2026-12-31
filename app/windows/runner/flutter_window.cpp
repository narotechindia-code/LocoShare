#include "flutter_window.h"

#include <ole2.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>

#include <atomic>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kWmBtHfpEvent = WM_APP + 201;

std::vector<uint8_t> ExtractShellThumbnailJpeg(const std::wstring& path, int size) {
  std::vector<uint8_t> out;
  if (path.empty()) return out;
  const int target = (size < 64) ? 64 : ((size > 512) ? 512 : size);

  IShellItemImageFactory* factory = nullptr;
  HRESULT hr = ::SHCreateItemFromParsingName(
      path.c_str(), nullptr, IID_PPV_ARGS(&factory));
  if (FAILED(hr) || !factory) return out;

  HBITMAP hbmp = nullptr;
  SIZE sz{target, target};
  hr = factory->GetImage(sz, SIIGBF_THUMBNAILONLY | SIIGBF_BIGGERSIZEOK, &hbmp);
  if (FAILED(hr) || !hbmp) {
    // Fallback for videos/images without cached thumbnail provider
    hr = factory->GetImage(sz, SIIGBF_RESIZETOFIT, &hbmp);
  }
  factory->Release();
  if (FAILED(hr) || !hbmp) return out;

  IWICImagingFactory* wic = nullptr;
  hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                          IID_PPV_ARGS(&wic));
  if (FAILED(hr) || !wic) {
    ::DeleteObject(hbmp);
    return out;
  }

  IWICBitmap* wic_bmp = nullptr;
  hr = wic->CreateBitmapFromHBITMAP(hbmp, nullptr, WICBitmapIgnoreAlpha, &wic_bmp);
  ::DeleteObject(hbmp);
  if (FAILED(hr) || !wic_bmp) {
    wic->Release();
    return out;
  }

  IStream* stream = nullptr;
  hr = ::CreateStreamOnHGlobal(nullptr, TRUE, &stream);
  if (SUCCEEDED(hr) && stream) {
    IWICBitmapEncoder* encoder = nullptr;
    if (SUCCEEDED(wic->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &encoder)) && encoder) {
      if (SUCCEEDED(encoder->Initialize(stream, WICBitmapEncoderNoCache))) {
        IWICBitmapFrameEncode* frame = nullptr;
        IPropertyBag2* props = nullptr;
        if (SUCCEEDED(encoder->CreateNewFrame(&frame, &props)) && frame) {
          if (props) {
            PROPBAG2 opt{};
            opt.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
            VARIANT val;
            ::VariantInit(&val);
            val.vt = VT_R4;
            val.fltVal = 0.80f;
            props->Write(1, &opt, &val);
            props->Release();
          }
          if (SUCCEEDED(frame->Initialize(nullptr)) &&
              SUCCEEDED(frame->WriteSource(wic_bmp, nullptr)) &&
              SUCCEEDED(frame->Commit()) &&
              SUCCEEDED(encoder->Commit())) {
            HGLOBAL hmem = nullptr;
            if (SUCCEEDED(::GetHGlobalFromStream(stream, &hmem)) && hmem) {
              const SIZE_T len = ::GlobalSize(hmem);
              const void* ptr = ::GlobalLock(hmem);
              if (ptr && len > 0) {
                const auto* b = static_cast<const uint8_t*>(ptr);
                out.assign(b, b + len);
              }
              if (ptr) ::GlobalUnlock(hmem);
            }
          }
          frame->Release();
        }
      }
      encoder->Release();
    }
    stream->Release();
  }

  wic_bmp->Release();
  wic->Release();
  return out;
}

// Minimal COM IDataObject carrying CF_HDROP for native drag-out to Explorer / Desktop / apps.
class HdropDataObject final : public IDataObject {
 public:
  explicit HdropDataObject(HGLOBAL hdrop) : hdrop_(hdrop) {}
  ~HdropDataObject() {
    if (hdrop_) ::GlobalFree(hdrop_);
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    if (riid == IID_IUnknown || riid == IID_IDataObject) {
      *ppv = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG c = --ref_;
    if (c == 0) delete this;
    return c;
  }
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC* fmt, STGMEDIUM* med) override {
    if (!fmt || !med) return E_POINTER;
    if (fmt->cfFormat != CF_HDROP || !(fmt->tymed & TYMED_HGLOBAL)) {
      return DV_E_FORMATETC;
    }
    const SIZE_T sz = ::GlobalSize(hdrop_);
    HGLOBAL copy = ::GlobalAlloc(GMEM_MOVEABLE, sz);
    if (!copy) return E_OUTOFMEMORY;
    void* dst = ::GlobalLock(copy);
    void* src = ::GlobalLock(hdrop_);
    if (dst && src) memcpy(dst, src, sz);
    ::GlobalUnlock(hdrop_);
    ::GlobalUnlock(copy);
    med->tymed = TYMED_HGLOBAL;
    med->hGlobal = copy;
    med->pUnkForRelease = nullptr;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC*, STGMEDIUM*) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC* fmt) override {
    if (!fmt) return E_POINTER;
    return (fmt->cfFormat == CF_HDROP && (fmt->tymed & TYMED_HGLOBAL)) ? S_OK : DV_E_FORMATETC;
  }
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC*, FORMATETC* out) override {
    if (out) out->ptd = nullptr;
    return DATA_S_SAMEFORMATETC;
  }
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC*, STGMEDIUM*, BOOL) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD, IEnumFORMATETC**) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*, DWORD, IAdviseSink*, DWORD*) override { return OLE_E_ADVISENOTSUPPORTED; }
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override { return OLE_E_ADVISENOTSUPPORTED; }
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override { return OLE_E_ADVISENOTSUPPORTED; }
 private:
  std::atomic<ULONG> ref_{1};
  HGLOBAL hdrop_;
};

class SimpleDropSource final : public IDropSource {
 public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    if (riid == IID_IUnknown || riid == IID_IDropSource) {
      *ppv = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG c = --ref_;
    if (c == 0) delete this;
    return c;
  }
  HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL esc, DWORD key_state) override {
    if (esc) return DRAGDROP_S_CANCEL;
    if (!(key_state & MK_LBUTTON)) return DRAGDROP_S_DROP;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override { return DRAGDROP_S_USEDEFAULTCURSORS; }
 private:
  std::atomic<ULONG> ref_{1};
};

bool StartNativeFileDragDrop(const std::vector<std::wstring>& paths) {
  if (paths.empty()) return false;
  std::wstring joined;
  for (const auto& p : paths) {
    joined.append(p);
    joined.push_back(L'\0');
  }
  joined.push_back(L'\0');

  const SIZE_T bytes = sizeof(DROPFILES) + joined.size() * sizeof(wchar_t);
  HGLOBAL hdrop = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes);
  if (!hdrop) return false;
  auto* df = static_cast<DROPFILES*>(::GlobalLock(hdrop));
  if (!df) {
    ::GlobalFree(hdrop);
    return false;
  }
  df->pFiles = sizeof(DROPFILES);
  df->fWide = TRUE;
  memcpy(reinterpret_cast<BYTE*>(df) + sizeof(DROPFILES), joined.data(),
         joined.size() * sizeof(wchar_t));
  ::GlobalUnlock(hdrop);

  auto* data_obj = new HdropDataObject(hdrop);
  auto* drop_src = new SimpleDropSource();
  DWORD effect = DROPEFFECT_NONE;
  const HRESULT hr = ::DoDragDrop(data_obj, drop_src,
                                  DROPEFFECT_COPY | DROPEFFECT_MOVE, &effect);
  drop_src->Release();
  data_obj->Release();
  return SUCCEEDED(hr);
}

uint64_t ParseHexBtAddr(const std::string& s) {
  uint64_t val = 0;
  for (char c : s) {
    val <<= 4;
    if (c >= '0' && c <= '9') val |= static_cast<uint64_t>(c - '0');
    else if (c >= 'a' && c <= 'f') val |= static_cast<uint64_t>(c - 'a' + 10);
    else if (c >= 'A' && c <= 'F') val |= static_cast<uint64_t>(c - 'A' + 10);
    else return 0;
  }
  return val;
}

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return {};
  int len = ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                  static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(len, 0);
  ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                        out.data(), len);
  return out;
}

bool RegReadDword(const wchar_t* subkey, const wchar_t* name, DWORD* out) {
  HKEY hkey = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &hkey) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD val = 0;
  DWORD size = sizeof(val);
  DWORD type = 0;
  LONG res = ::RegQueryValueExW(hkey, name, nullptr, &type,
                                reinterpret_cast<BYTE*>(&val), &size);
  ::RegCloseKey(hkey);
  if (res == ERROR_SUCCESS && type == REG_DWORD) {
    *out = val;
    return true;
  }
  return false;
}

bool RegReadString(const wchar_t* subkey, const wchar_t* name,
                   std::wstring* out) {
  HKEY hkey = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &hkey) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD size = 0;
  DWORD type = 0;
  if (::RegQueryValueExW(hkey, name, nullptr, &type, nullptr, &size) !=
          ERROR_SUCCESS ||
      size == 0) {
    ::RegCloseKey(hkey);
    return false;
  }
  std::wstring buf(size / sizeof(wchar_t) + 1, 0);
  LONG res = ::RegQueryValueExW(hkey, name, nullptr, &type,
                                reinterpret_cast<BYTE*>(buf.data()), &size);
  ::RegCloseKey(hkey);
  if (res == ERROR_SUCCESS) {
    buf.resize(wcslen(buf.c_str()));
    *out = std::move(buf);
    return true;
  }
  return false;
}

bool CheckFirewallRuleNoWindow() {
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi = {};
  wchar_t cmd[] =
      L"netsh.exe advfirewall firewall show rule name=\"LocoShare\"";
  if (!::CreateProcessW(nullptr, cmd, nullptr, nullptr, FALSE,
                        CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return false;
  }
  ::WaitForSingleObject(pi.hProcess, 4000);
  DWORD code = 1;
  ::GetExitCodeProcess(pi.hProcess, &code);
  ::CloseHandle(pi.hProcess);
  ::CloseHandle(pi.hThread);
  return code == 0;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Stacked native Crabbiq-style desktop popups + separate OS Screen Mirror window + standalone Bluetooth HFP
  desktop_popup_ = std::make_unique<DesktopPopupManager>();
  mirror_window_ = std::make_unique<ScreenMirrorWindow>();
  bt_hfp_ = std::make_unique<BtHfpManager>();
  bt_hfp_->SetEventCallback([this](const BtHfpEvent& ev) {
    {
      std::lock_guard<std::mutex> lk(bt_events_mu_);
      bt_events_queue_.push_back(ev);
    }
    if (GetHandle()) {
      ::PostMessageW(GetHandle(), kWmBtHfpEvent, 0, 0);
    }
  });
  win32_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.narotech.locoshare/win32",
          &flutter::StandardMethodCodec::GetInstance());

  desktop_popup_->SetActionCallback(
      [this](const std::string& action, const std::string& peer_id,
             const std::string& extra, const std::string& notif_key) {
        if (!win32_channel_) return;
        flutter::EncodableMap args;
        args[flutter::EncodableValue("action")] =
            flutter::EncodableValue(action);
        args[flutter::EncodableValue("peerId")] =
            flutter::EncodableValue(peer_id);
        args[flutter::EncodableValue("extra")] =
            flutter::EncodableValue(extra);
        args[flutter::EncodableValue("notifKey")] =
            flutter::EncodableValue(notif_key);
        win32_channel_->InvokeMethod(
            "onDesktopPopupAction",
            std::make_unique<flutter::EncodableValue>(args));
      });

  mirror_window_->SetInputCallback(
      [this](const std::string& kind, double norm_x, double norm_y,
             double norm_x2, double norm_y2, int dur_ms,
             const std::string& action, int vk, const std::string& text) {
        if (!win32_channel_) return;
        flutter::EncodableMap args;
        args[flutter::EncodableValue("inputKind")] = flutter::EncodableValue(kind);
        args[flutter::EncodableValue("x")] = flutter::EncodableValue(norm_x);
        args[flutter::EncodableValue("y")] = flutter::EncodableValue(norm_y);
        args[flutter::EncodableValue("x1")] = flutter::EncodableValue(norm_x);
        args[flutter::EncodableValue("y1")] = flutter::EncodableValue(norm_y);
        args[flutter::EncodableValue("x2")] = flutter::EncodableValue(norm_x2);
        args[flutter::EncodableValue("y2")] = flutter::EncodableValue(norm_y2);
        args[flutter::EncodableValue("dur")] = flutter::EncodableValue(dur_ms);
        args[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
        args[flutter::EncodableValue("vk")] = flutter::EncodableValue(vk);
        args[flutter::EncodableValue("char")] = flutter::EncodableValue(text);
        win32_channel_->InvokeMethod(
            "onMirrorWindowInput",
            std::make_unique<flutter::EncodableValue>(args));
      });
  mirror_window_->SetCloseCallback([this]() {
    if (!win32_channel_) return;
    win32_channel_->InvokeMethod("onMirrorWindowClosed", nullptr);
  });

  win32_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "showDesktopPopup") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          auto get_str = [&](const char* k) -> std::string {
            auto it = args->find(flutter::EncodableValue(k));
            if (it != args->end()) {
              if (auto* s = std::get_if<std::string>(&it->second)) return *s;
            }
            return {};
          };
          auto get_int = [&](const char* k, int64_t def) -> int64_t {
            auto it = args->find(flutter::EncodableValue(k));
            if (it != args->end()) {
              if (auto* v = std::get_if<int32_t>(&it->second)) return *v;
              if (auto* v = std::get_if<int64_t>(&it->second)) return *v;
            }
            return def;
          };
          auto get_bool = [&](const char* k, bool def) -> bool {
            auto it = args->find(flutter::EncodableValue(k));
            if (it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) return *b;
            }
            return def;
          };

          auto get_bytes = [&](const char* k) -> std::vector<uint8_t> {
            auto it = args->find(flutter::EncodableValue(k));
            if (it != args->end()) {
              if (auto* b = std::get_if<std::vector<uint8_t>>(&it->second)) {
                return *b;
              }
            }
            return {};
          };

          const int64_t rgb = get_int("accentRgb", 0xFFD54F);
          DesktopPopup::Options opts;
          opts.title = Utf8ToWide(get_str("title"));
          opts.body = Utf8ToWide(get_str("body"));
          opts.app_name = Utf8ToWide(get_str("appName"));
          opts.kind = get_str("kind");
          opts.peer_id = get_str("peerId");
          opts.otp_code = get_str("otpCode");
          opts.notif_key = get_str("notifKey");
          opts.can_reply = get_bool("canReply", false);
          opts.thumb_bgra = get_bytes("thumbBgra");
          opts.thumb_w = static_cast<int>(get_int("thumbW", 0));
          opts.thumb_h = static_cast<int>(get_int("thumbH", 0));
          opts.icon_bgra = get_bytes("iconBgra");
          opts.icon_w = static_cast<int>(get_int("iconW", 0));
          opts.icon_h = static_cast<int>(get_int("iconH", 0));
          opts.accent_color =
              RGB((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
          opts.is_dark = get_bool("isDark", true);
          desktop_popup_->Show(opts);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "updateDesktopPopupFeedback") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args && desktop_popup_) {
            bool ok = false;
            std::string msg;
            if (auto it = args->find(flutter::EncodableValue("ok"));
                it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) ok = *b;
            }
            if (auto it = args->find(flutter::EncodableValue("message"));
                it != args->end()) {
              if (auto* s = std::get_if<std::string>(&it->second)) msg = *s;
            }
            desktop_popup_->ShowActionResult(ok, Utf8ToWide(msg));
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "hideCallPopup") {
          std::string peer_id;
          if (const auto* s = std::get_if<std::string>(call.arguments())) {
            peer_id = *s;
          }
          if (desktop_popup_) desktop_popup_->HideCallPopup(peer_id);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "hideDesktopPopup") {
          if (desktop_popup_) desktop_popup_->HideAll();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "openMirrorWindow") {
          bool ok = false;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto get_str = [&](const char* k, const char* def) -> std::string {
              auto it = args->find(flutter::EncodableValue(k));
              if (it != args->end()) {
                if (auto* s = std::get_if<std::string>(&it->second)) return *s;
              }
              return def;
            };
            auto get_bool = [&](const char* k, bool def) -> bool {
              auto it = args->find(flutter::EncodableValue(k));
              if (it != args->end()) {
                if (auto* b = std::get_if<bool>(&it->second)) return *b;
              }
              return def;
            };
            auto get_rgb = [&](const char* k, int64_t def) -> COLORREF {
              int64_t v = def;
              auto it = args->find(flutter::EncodableValue(k));
              if (it != args->end()) {
                if (auto* i32 = std::get_if<int32_t>(&it->second)) v = *i32;
                if (auto* i64 = std::get_if<int64_t>(&it->second)) v = *i64;
              }
              return RGB((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
            };
            ScreenMirrorWindow::Theme th;
            th.is_dark = get_bool("isDark", true);
            th.bg = get_rgb("bgRgb", th.is_dark ? 0x0D1117 : 0xFAF8F3);
            th.card = get_rgb("cardRgb", th.is_dark ? 0x161B22 : 0xFFFFFF);
            th.border = get_rgb("borderRgb", th.is_dark ? 0x30363D : 0xE6E2D8);
            th.text = get_rgb("textRgb", th.is_dark ? 0xF0F6FC : 0x171717);
            th.sub_text = get_rgb("subTextRgb", th.is_dark ? 0x8B949E : 0x6B6B6B);
            th.accent = get_rgb("accentRgb", 0xFFD54F);
            if (mirror_window_) {
              ok = mirror_window_->Open(
                  Utf8ToWide(get_str("title", "Screen Mirror")),
                  get_bool("isAndroid", false),
                  th);
            }
          }
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "updateMirrorFrame") {
          if (mirror_window_ && mirror_window_->IsOpen()) {
            if (const auto* bytes = std::get_if<std::vector<uint8_t>>(call.arguments())) {
              mirror_window_->UpdateFrameJpeg(bytes->data(), bytes->size());
            }
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setMirrorLocked") {
          bool locked = false;
          if (auto* b = std::get_if<bool>(call.arguments())) locked = *b;
          if (mirror_window_) mirror_window_->SetLocked(locked);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "closeMirrorWindow") {
          if (mirror_window_) mirror_window_->Close();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "getFileThumbnail") {
          std::string path;
          int size = 256;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it_p = args->find(flutter::EncodableValue("path"));
            if (it_p != args->end()) {
              if (auto* s = std::get_if<std::string>(&it_p->second)) path = *s;
            }
            auto it_s = args->find(flutter::EncodableValue("size"));
            if (it_s != args->end()) {
              if (auto* i = std::get_if<int32_t>(&it_s->second)) size = *i;
              if (auto* i = std::get_if<int64_t>(&it_s->second)) size = static_cast<int>(*i);
            }
          }
          auto jpeg = ExtractShellThumbnailJpeg(Utf8ToWide(path), size);
          if (!jpeg.empty()) {
            result->Success(flutter::EncodableValue(jpeg));
          } else {
            result->Success(flutter::EncodableValue());
          }
        } else if (method == "checkWindowsPermissions") {
          bool mic = true;
          std::wstring mic_val;
          if (RegReadString(
                  L"Software\\Microsoft\\Windows\\CurrentVersion\\"
                  L"CapabilityAccessManager\\ConsentStore\\microphone",
                  L"Value", &mic_val)) {
            mic = (_wcsicmp(mic_val.c_str(), L"Allow") == 0);
          }
          DWORD toast_en = 1;
          bool notif = true;
          if (RegReadDword(
                  L"Software\\Microsoft\\Windows\\CurrentVersion\\"
                  L"PushNotifications",
                  L"ToastEnabled", &toast_en)) {
            notif = (toast_en != 0);
          }
          std::wstring run_val;
          bool startup = RegReadString(
              L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
              L"LocoShare", &run_val);
          bool fw = CheckFirewallRuleNoWindow();

          flutter::EncodableMap map;
          map[flutter::EncodableValue("microphone")] =
              flutter::EncodableValue(mic);
          map[flutter::EncodableValue("notifications")] =
              flutter::EncodableValue(notif);
          map[flutter::EncodableValue("firewall")] =
              flutter::EncodableValue(fw);
          map[flutter::EncodableValue("startup")] =
              flutter::EncodableValue(startup);
          result->Success(flutter::EncodableValue(map));
        } else if (method == "listBtPhones") {
          flutter::EncodableList list;
          if (bt_hfp_) {
            for (const auto& p : bt_hfp_->ListPairedPhones()) {
              flutter::EncodableMap m;
              m[flutter::EncodableValue("name")] = flutter::EncodableValue(p.name);
              m[flutter::EncodableValue("address")] = flutter::EncodableValue(p.address_hex);
              m[flutter::EncodableValue("connected")] = flutter::EncodableValue(p.connected);
              m[flutter::EncodableValue("authenticated")] = flutter::EncodableValue(p.authenticated);
              list.push_back(flutter::EncodableValue(std::move(m)));
            }
          }
          result->Success(flutter::EncodableValue(std::move(list)));
        } else if (method == "connectBtHfp") {
          std::string addr_hex;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (auto it = args->find(flutter::EncodableValue("address")); it != args->end()) {
              if (auto* s = std::get_if<std::string>(&it->second)) addr_hex = *s;
            }
          }
          std::string mode, status;
          bool ok = false;
          if (bt_hfp_) {
            const uint64_t addr = ParseHexBtAddr(addr_hex);
            ok = (addr != 0) && bt_hfp_->ConnectRfcomm(addr, &mode, &status);
          }
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("mode")] = flutter::EncodableValue(mode);
          res[flutter::EncodableValue("status")] = flutter::EncodableValue(status);
          res[flutter::EncodableValue("rfcommConnected")] =
              flutter::EncodableValue(bt_hfp_ ? bt_hfp_->IsRfcommConnected() : false);
          result->Success(flutter::EncodableValue(std::move(res)));
        } else if (method == "disconnectBtHfp") {
          if (bt_hfp_) bt_hfp_->DisconnectAll();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "btHfpDial") {
          std::string num;
          if (auto* s = std::get_if<std::string>(call.arguments())) num = *s;
          result->Success(flutter::EncodableValue(bt_hfp_ ? bt_hfp_->Dial(num) : false));
        } else if (method == "btHfpAnswer") {
          result->Success(flutter::EncodableValue(bt_hfp_ ? bt_hfp_->Answer() : false));
        } else if (method == "btHfpHangup") {
          result->Success(flutter::EncodableValue(bt_hfp_ ? bt_hfp_->Hangup() : false));
        } else if (method == "startBtAudioBridge") {
          std::string hint;
          if (auto* s = std::get_if<std::string>(call.arguments())) hint = *s;
          std::string status;
          bool ok = bt_hfp_ ? bt_hfp_->StartAudioBridge(hint, &status) : false;
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("status")] = flutter::EncodableValue(status);
          result->Success(flutter::EncodableValue(std::move(res)));
        } else if (method == "stopBtAudioBridge") {
          if (bt_hfp_) bt_hfp_->StopAudioBridge();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setBtAudioMuted") {
          bool muted = false;
          if (auto* b = std::get_if<bool>(call.arguments())) muted = *b;
          if (bt_hfp_) bt_hfp_->SetMuted(muted);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "startFileDragOut") {
          std::vector<std::wstring> wide_paths;
          if (const auto* list = std::get_if<flutter::EncodableList>(call.arguments())) {
            for (const auto& item : *list) {
              if (const auto* s = std::get_if<std::string>(&item)) {
                auto w = Utf8ToWide(*s);
                for (auto& ch : w) if (ch == L'/') ch = L'\\';
                if (!w.empty()) wide_paths.push_back(std::move(w));
              }
            }
          }
          const bool ok = StartNativeFileDragDrop(wide_paths);
          result->Success(flutter::EncodableValue(ok));
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (GetHandle() && !::IsWindowVisible(GetHandle())) {
      this->Show();
    }
  });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  bt_hfp_.reset();
  mirror_window_.reset();
  desktop_popup_.reset();
  win32_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  static const UINT kWmShowExisting =
      ::RegisterWindowMessageW(L"Narotech.LocoShare.ShowWindow");
  if (message == kWmShowExisting) {
    if (::IsIconic(hwnd)) {
      ::ShowWindow(hwnd, SW_RESTORE);
    } else if (!::IsWindowVisible(hwnd)) {
      ::ShowWindow(hwnd, SW_SHOW);
    }
    ::SetForegroundWindow(hwnd);
    if (flutter_controller_) {
      flutter_controller_->ForceRedraw();
    }
    return 0;
  }

  switch (message) {
    case kWmBtHfpEvent: {
      std::vector<BtHfpEvent> pending;
      {
        std::lock_guard<std::mutex> lk(bt_events_mu_);
        pending.swap(bt_events_queue_);
      }
      if (win32_channel_) {
        for (const auto& ev : pending) {
          flutter::EncodableMap m;
          m[flutter::EncodableValue("type")] = flutter::EncodableValue(ev.type);
          m[flutter::EncodableValue("state")] = flutter::EncodableValue(ev.state);
          m[flutter::EncodableValue("number")] = flutter::EncodableValue(ev.number);
          m[flutter::EncodableValue("statusText")] = flutter::EncodableValue(ev.status_text);
          m[flutter::EncodableValue("active")] = flutter::EncodableValue(ev.active);
          m[flutter::EncodableValue("rfcommConnected")] =
              flutter::EncodableValue(ev.rfcomm_connected);
          win32_channel_->InvokeMethod(
              "onBtHfpEvent",
              std::make_unique<flutter::EncodableValue>(std::move(m)));
        }
      }
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_SIZE: {
      const LRESULT lr = Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (flutter_controller_ && wparam != SIZE_MINIMIZED) {
        const RECT r = GetClientArea();
        if (r.right > r.left && r.bottom > r.top) {
          flutter_controller_->ForceRedraw();
        }
      }
      return lr;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
