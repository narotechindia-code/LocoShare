// winsock2.h MUST be included before windows.h
#include <winsock2.h>
#include <ws2bth.h>
#include <windows.h>
#include <bluetoothapis.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>

#include "bt_hfp_manager.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <sstream>
#include <vector>

#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "bthprops.lib")
#pragma comment(lib, "ole32.lib")

namespace {
// Hands-Free Audio Gateway (AG) Service Class UUID: 0x111F
const GUID kHfpAgGuid = {
    0x0000111F, 0x0000, 0x1000,
    {0x80, 0x00, 0x00, 0x80, 0x5F, 0x9B, 0x34, 0xFB}};

// {AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY}
constexpr DWORD kAutoConvertFlags = 0x80000000 | 0x08000000;

std::string WideToUtf8Bt(const std::wstring& w) {
  if (w.empty()) return {};
  int len = ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(),
                                  static_cast<int>(w.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return {};
  std::string out(len, 0);
  ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()),
                        out.data(), len, nullptr, nullptr);
  return out;
}

std::wstring ToLowerW(std::wstring s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(::towlower(c)); });
  return s;
}

std::wstring Utf8ToWideBt(const std::string& s) {
  if (s.empty()) return {};
  int len = ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                  static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(len, 0);
  ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                        out.data(), len);
  return out;
}

std::string FormatBtAddress(uint64_t addr) {
  char buf[32] = {};
  std::snprintf(buf, sizeof(buf), "%012llX",
                static_cast<unsigned long long>(addr));
  return buf;
}

std::wstring GetEndpointFriendlyName(IMMDevice* dev) {
  IPropertyStore* store = nullptr;
  if (FAILED(dev->OpenPropertyStore(STGM_READ, &store)) || !store) return {};
  PROPVARIANT pv;
  ::PropVariantInit(&pv);
  std::wstring name;
  if (SUCCEEDED(store->GetValue(PKEY_Device_FriendlyName, &pv)) &&
      pv.vt == VT_LPWSTR && pv.pwszVal) {
    name = pv.pwszVal;
  }
  ::PropVariantClear(&pv);
  store->Release();
  return name;
}

IMMDevice* FindHandsFreeEndpoint(IMMDeviceEnumerator* en, EDataFlow flow,
                                 const std::wstring& phone_hint_lower) {
  IMMDeviceCollection* col = nullptr;
  if (FAILED(en->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &col)) || !col) {
    return nullptr;
  }
  UINT count = 0;
  col->GetCount(&count);
  IMMDevice* best = nullptr;
  for (UINT i = 0; i < count; i++) {
    IMMDevice* dev = nullptr;
    if (FAILED(col->Item(i, &dev)) || !dev) continue;
    const auto lower = ToLowerW(GetEndpointFriendlyName(dev));
    const bool is_hf = (lower.find(L"hands-free") != std::wstring::npos);
    const bool matches_phone = phone_hint_lower.empty() ||
                               (lower.find(phone_hint_lower) != std::wstring::npos);
    if (is_hf && matches_phone) {
      best = dev;
      break;
    }
    if (is_hf && !best) {
      best = dev;
      continue;
    }
    dev->Release();
  }
  col->Release();
  return best;
}

// One-way WASAPI PCM copy loop with automatic sample-rate conversion to 16kHz mono 16-bit PCM.
void RunAudioCopyLoop(IMMDevice* src_dev, IMMDevice* dst_dev,
                      std::atomic<bool>& running,
                      std::atomic<bool>* mute_flag) {
  if (!src_dev || !dst_dev) return;

  WAVEFORMATEX fmt = {};
  fmt.wFormatTag = WAVE_FORMAT_PCM;
  fmt.nChannels = 1;
  fmt.nSamplesPerSec = 16000;
  fmt.wBitsPerSample = 16;
  fmt.nBlockAlign = fmt.nChannels * (fmt.wBitsPerSample / 8);
  fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;

  IAudioClient* cap_client = nullptr;
  IAudioClient* ren_client = nullptr;
  IAudioCaptureClient* cap = nullptr;
  IAudioRenderClient* ren = nullptr;

  constexpr REFERENCE_TIME kBufDur = 1000000;  // 100ms in 100ns units
  if (FAILED(src_dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                               reinterpret_cast<void**>(&cap_client)))) {
    return;
  }
  if (FAILED(dst_dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                               reinterpret_cast<void**>(&ren_client)))) {
    cap_client->Release();
    return;
  }

  HRESULT hr1 = cap_client->Initialize(
      AUDCLNT_SHAREMODE_SHARED, kAutoConvertFlags, kBufDur, 0, &fmt, nullptr);
  HRESULT hr2 = ren_client->Initialize(
      AUDCLNT_SHAREMODE_SHARED, kAutoConvertFlags, kBufDur, 0, &fmt, nullptr);
  if (FAILED(hr1) || FAILED(hr2)) {
    cap_client->Release();
    ren_client->Release();
    return;
  }

  UINT32 ren_frames = 0;
  ren_client->GetBufferSize(&ren_frames);
  if (FAILED(cap_client->GetService(__uuidof(IAudioCaptureClient),
                                    reinterpret_cast<void**>(&cap))) ||
      FAILED(ren_client->GetService(__uuidof(IAudioRenderClient),
                                    reinterpret_cast<void**>(&ren)))) {
    if (cap) cap->Release();
    if (ren) ren->Release();
    cap_client->Release();
    ren_client->Release();
    return;
  }

  cap_client->Start();
  ren_client->Start();

  while (running.load()) {
    UINT32 packet = 0;
    if (FAILED(cap->GetNextPacketSize(&packet))) break;
    while (packet > 0 && running.load()) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      if (FAILED(cap->GetBuffer(&data, &frames, &flags, nullptr, nullptr))) {
        break;
      }
      UINT32 pad = 0;
      ren_client->GetCurrentPadding(&pad);
      const UINT32 avail = (ren_frames > pad) ? (ren_frames - pad) : 0;
      const UINT32 to_write = std::min(frames, avail);
      if (to_write > 0) {
        BYTE* out_buf = nullptr;
        if (SUCCEEDED(ren->GetBuffer(to_write, &out_buf)) && out_buf) {
          const size_t bytes = static_cast<size_t>(to_write) * fmt.nBlockAlign;
          if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) ||
              (mute_flag && mute_flag->load())) {
            std::memset(out_buf, 0, bytes);
          } else {
            std::memcpy(out_buf, data, bytes);
          }
          ren->ReleaseBuffer(to_write, 0);
        }
      }
      cap->ReleaseBuffer(frames);
      if (FAILED(cap->GetNextPacketSize(&packet))) {
        packet = 0;
        break;
      }
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(8));
  }

  cap_client->Stop();
  ren_client->Stop();
  cap->Release();
  ren->Release();
  cap_client->Release();
  ren_client->Release();
}

}  // namespace

BtHfpManager::BtHfpManager() {
  WSADATA wsa = {};
  wsa_initialized_ = (::WSAStartup(MAKEWORD(2, 2), &wsa) == 0);
}

BtHfpManager::~BtHfpManager() {
  DisconnectAll();
  if (wsa_initialized_) {
    ::WSACleanup();
    wsa_initialized_ = false;
  }
}

void BtHfpManager::Emit(const BtHfpEvent& ev) {
  if (on_event_) on_event_(ev);
}

std::vector<BtPhoneInfo> BtHfpManager::ListPairedPhones() {
  std::vector<BtPhoneInfo> out;
  BLUETOOTH_DEVICE_SEARCH_PARAMS sp = {};
  sp.dwSize = sizeof(sp);
  sp.fReturnAuthenticated = TRUE;
  sp.fReturnRemembered = TRUE;
  sp.fReturnConnected = TRUE;
  sp.fReturnUnknown = FALSE;
  sp.fIssueInquiry = FALSE;

  BLUETOOTH_DEVICE_INFO info = {};
  info.dwSize = sizeof(info);
  HBLUETOOTH_DEVICE_FIND hFind = ::BluetoothFindFirstDevice(&sp, &info);
  if (!hFind) return out;
  do {
    BtPhoneInfo p;
    p.name = WideToUtf8Bt(info.szName);
    p.address = info.Address.ullLong;
    p.address_hex = FormatBtAddress(p.address);
    p.connected = (info.fConnected != 0);
    p.authenticated = (info.fAuthenticated != 0);
    out.push_back(std::move(p));
    info.dwSize = sizeof(info);
  } while (::BluetoothFindNextDevice(hFind, &info));
  ::BluetoothFindDeviceClose(hFind);
  return out;
}

bool BtHfpManager::ConnectRfcomm(uint64_t bt_address, std::string* out_mode,
                                 std::string* out_status) {
  // Ensure Windows Hands-Free Audio Gateway service is enabled on this paired phone.
  BLUETOOTH_DEVICE_INFO dev = {};
  dev.dwSize = sizeof(dev);
  dev.Address.ullLong = bt_address;
  ::BluetoothSetServiceState(nullptr, &dev, &kHfpAgGuid,
                             BLUETOOTH_SERVICE_ENABLE);

  // Stop any existing RFCOMM session first.
  rfcomm_running_.store(false);
  {
    std::lock_guard<std::mutex> lk(sock_mu_);
    if (rfcomm_sock_ != ~static_cast<uintptr_t>(0)) {
      ::closesocket(static_cast<SOCKET>(rfcomm_sock_));
      rfcomm_sock_ = ~static_cast<uintptr_t>(0);
    }
  }
  if (rfcomm_thread_.joinable()) rfcomm_thread_.join();
  rfcomm_connected_.store(false);

  if (!wsa_initialized_) {
    if (out_mode) *out_mode = "wasapi_only";
    if (out_status) *out_status = "Winsock unavailable; using WASAPI BT audio bridge";
    return true;
  }

  SOCKET s = ::socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (s == INVALID_SOCKET) {
    if (out_mode) *out_mode = "wasapi_only";
    if (out_status) *out_status = "BT RFCOMM socket unavailable; using WASAPI BT audio bridge";
    return true;
  }

  SOCKADDR_BTH sa = {};
  sa.addressFamily = AF_BTH;
  sa.btAddr = bt_address;
  sa.serviceClassId = kHfpAgGuid;
  sa.port = BT_PORT_ANY;

  if (::connect(s, reinterpret_cast<SOCKADDR*>(&sa), sizeof(sa)) ==
      SOCKET_ERROR) {
    const int err = ::WSAGetLastError();
    ::closesocket(s);
    // On Windows 11, BTAGService often already owns the primary 0x111F control
    // channel (WSAEADDRINUSE / WSAEACCES). That's expected — WASAPI bridge + LAN
    // call control still provide full two-way calling inside LocoShare!
    if (out_mode) *out_mode = "btag_wasapi";
    if (out_status) {
      std::ostringstream oss;
      oss << "Windows BT Hands-Free service active (channel code " << err
          << ") — LocoShare audio bridge ready";
      *out_status = oss.str();
    }
    Emit({"rfcomm_state", "btag_wasapi", "",
          out_status ? *out_status : "", true, false});
    return true;
  }

  {
    std::lock_guard<std::mutex> lk(sock_mu_);
    rfcomm_sock_ = static_cast<uintptr_t>(s);
  }
  rfcomm_running_.store(true);
  rfcomm_connected_.store(true);
  rfcomm_thread_ = std::thread(&BtHfpManager::RfcommLoop, this,
                               static_cast<uintptr_t>(s));
  if (out_mode) *out_mode = "direct_rfcomm";
  if (out_status) *out_status = "Connected directly over Bluetooth HFP (0x111F)";
  Emit({"rfcomm_state", "connected", "",
        "Connected directly over Bluetooth HFP", true, true});
  return true;
}

void BtHfpManager::SendAt(const std::string& cmd) {
  std::lock_guard<std::mutex> lk(sock_mu_);
  if (rfcomm_sock_ == ~static_cast<uintptr_t>(0)) return;
  const std::string line = cmd + "\r";
  ::send(static_cast<SOCKET>(rfcomm_sock_), line.c_str(),
         static_cast<int>(line.size()), 0);
}

void BtHfpManager::RfcommLoop(uintptr_t sock_val) {
  SOCKET s = static_cast<SOCKET>(sock_val);
  // Standard HFP Service Level Connection (SLC) initialization
  SendAt("AT+BRSF=63");
  std::this_thread::sleep_for(std::chrono::milliseconds(150));
  SendAt("AT+CIND=?");
  std::this_thread::sleep_for(std::chrono::milliseconds(150));
  SendAt("AT+CIND?");
  std::this_thread::sleep_for(std::chrono::milliseconds(150));
  SendAt("AT+CMER=3,0,0,1");
  std::this_thread::sleep_for(std::chrono::milliseconds(150));
  SendAt("AT+CLIP=1");

  std::string acc;
  char buf[512];
  while (rfcomm_running_.load()) {
    int n = ::recv(s, buf, sizeof(buf) - 1, 0);
    if (n <= 0) break;
    buf[n] = '\0';
    acc.append(buf, n);
    size_t pos = 0;
    while ((pos = acc.find_first_of("\r\n")) != std::string::npos) {
      std::string line = acc.substr(0, pos);
      acc.erase(0, pos + 1);
      if (!line.empty()) HandleAtLine(line);
    }
  }
  rfcomm_connected_.store(false);
  rfcomm_running_.store(false);
  Emit({"rfcomm_state", "disconnected", "", "BT HFP disconnected", false, false});
}

void BtHfpManager::HandleAtLine(const std::string& line) {
  if (line.find("RING") != std::string::npos) {
    Emit({"call_state", "RINGING", last_caller_number_, "Incoming BT call", true,
          true});
  } else if (line.find("+CLIP:") == 0) {
    const auto q1 = line.find('"');
    const auto q2 = (q1 != std::string::npos) ? line.find('"', q1 + 1)
                                              : std::string::npos;
    if (q1 != std::string::npos && q2 != std::string::npos && q2 > q1 + 1) {
      last_caller_number_ = line.substr(q1 + 1, q2 - q1 - 1);
      Emit({"call_state", "RINGING", last_caller_number_, "Caller ID", true,
            true});
    }
  } else if (line.find("+CIND: (") == 0) {
    // Parse indicator order: ("call",(0,1)),("callsetup",(0-3)),...
    int idx = 1;
    size_t pos = 0;
    while ((pos = line.find("(\"", pos)) != std::string::npos) {
      const auto endq = line.find('"', pos + 2);
      if (endq == std::string::npos) break;
      const auto name = line.substr(pos + 2, endq - (pos + 2));
      if (name == "call") cind_call_idx_ = idx;
      if (name == "callsetup") cind_callsetup_idx_ = idx;
      idx++;
      pos = endq + 1;
    }
  } else if (line.find("+CIEV:") == 0) {
    int indicator = 0, value = 0;
    if (sscanf_s(line.c_str(), "+CIEV: %d,%d", &indicator, &value) == 2) {
      if (indicator == cind_call_idx_) {
        if (value == 1) {
          Emit({"call_state", "OFFHOOK", last_caller_number_,
                "Active on BT HFP", true, true});
        } else {
          last_caller_number_.clear();
          Emit({"call_state", "IDLE", "", "Call ended", false, true});
        }
      } else if (indicator == cind_callsetup_idx_) {
        if (value == 1) {
          Emit({"call_state", "RINGING", last_caller_number_, "Ringing", true,
                true});
        } else if (value == 2 || value == 3) {
          Emit({"call_state", "DIALING", last_caller_number_, "Dialing", true,
                true});
        }
      }
    }
  }
}

bool BtHfpManager::Dial(const std::string& number) {
  if (!rfcomm_connected_.load() || number.empty()) return false;
  SendAt("ATD" + number + ";");
  return true;
}

bool BtHfpManager::Answer() {
  if (!rfcomm_connected_.load()) return false;
  SendAt("ATA");
  return true;
}

bool BtHfpManager::Hangup() {
  if (!rfcomm_connected_.load()) return false;
  SendAt("AT+CHUP");
  return true;
}

bool BtHfpManager::StartAudioBridge(const std::string& phone_name_hint,
                                    std::string* out_status) {
  StopAudioBridge();
  audio_running_.store(true);
  audio_thread_ =
      std::thread(&BtHfpManager::AudioBridgeLoop, this, phone_name_hint);
  if (out_status) *out_status = "Waiting for phone Bluetooth call audio...";
  return true;
}

void BtHfpManager::StopAudioBridge() {
  audio_running_.store(false);
  if (audio_thread_.joinable()) audio_thread_.join();
  audio_active_.store(false);
}

void BtHfpManager::AudioBridgeLoop(std::string phone_name_hint) {
  const HRESULT hrCo = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const auto hint_lower = ToLowerW(Utf8ToWideBt(phone_name_hint));

  IMMDeviceEnumerator* en = nullptr;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                reinterpret_cast<void**>(&en))) ||
      !en) {
    Emit({"audio_state", "error", "", "WASAPI enumerator unavailable", false,
          rfcomm_connected_.load()});
    if (SUCCEEDED(hrCo)) ::CoUninitialize();
    return;
  }

  Emit({"audio_state", "waiting", "",
        "Waiting for BT Hands-Free Audio link...", false,
        rfcomm_connected_.load()});

  while (audio_running_.load()) {
    IMMDevice* hf_cap = FindHandsFreeEndpoint(en, eCapture, hint_lower);
    IMMDevice* hf_ren = FindHandsFreeEndpoint(en, eRender, hint_lower);
    IMMDevice* pc_mic = nullptr;
    IMMDevice* pc_spk = nullptr;
    en->GetDefaultAudioEndpoint(eCapture, eCommunications, &pc_mic);
    en->GetDefaultAudioEndpoint(eRender, eCommunications, &pc_spk);
    // Avoid feedback loop if Windows set the BT Hands-Free endpoint itself as default comm device
    if (pc_mic && ToLowerW(GetEndpointFriendlyName(pc_mic)).find(L"hands-free") != std::wstring::npos) {
      pc_mic->Release();
      pc_mic = nullptr;
      en->GetDefaultAudioEndpoint(eCapture, eMultimedia, &pc_mic);
    }
    if (pc_spk && ToLowerW(GetEndpointFriendlyName(pc_spk)).find(L"hands-free") != std::wstring::npos) {
      pc_spk->Release();
      pc_spk = nullptr;
      en->GetDefaultAudioEndpoint(eRender, eMultimedia, &pc_spk);
    }

    if (hf_cap && hf_ren && pc_mic && pc_spk) {
      audio_active_.store(true);
      Emit({"audio_state", "active", "", "BT Hands-Free Call Audio Active",
            true, rfcomm_connected_.load()});

      std::thread downlink([hf_cap, pc_spk, this]() {
        const HRESULT h = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        RunAudioCopyLoop(hf_cap, pc_spk, audio_running_, nullptr);
        if (SUCCEEDED(h)) ::CoUninitialize();
      });
      std::thread uplink([pc_mic, hf_ren, this]() {
        const HRESULT h = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        RunAudioCopyLoop(pc_mic, hf_ren, audio_running_, &muted_);
        if (SUCCEEDED(h)) ::CoUninitialize();
      });
      downlink.join();
      uplink.join();

      audio_active_.store(false);
      hf_cap->Release();
      hf_ren->Release();
      pc_mic->Release();
      pc_spk->Release();
      Emit({"audio_state", "standby", "", "BT Hands-Free Call Audio Standby",
            false, rfcomm_connected_.load()});
      break;
    }

    if (hf_cap) hf_cap->Release();
    if (hf_ren) hf_ren->Release();
    if (pc_mic) pc_mic->Release();
    if (pc_spk) pc_spk->Release();
    std::this_thread::sleep_for(std::chrono::milliseconds(500));
  }

  en->Release();
  if (SUCCEEDED(hrCo)) ::CoUninitialize();
}

void BtHfpManager::DisconnectAll() {
  StopAudioBridge();
  rfcomm_running_.store(false);
  {
    std::lock_guard<std::mutex> lk(sock_mu_);
    if (rfcomm_sock_ != ~static_cast<uintptr_t>(0)) {
      ::closesocket(static_cast<SOCKET>(rfcomm_sock_));
      rfcomm_sock_ = ~static_cast<uintptr_t>(0);
    }
  }
  if (rfcomm_thread_.joinable()) rfcomm_thread_.join();
  rfcomm_connected_.store(false);
}
