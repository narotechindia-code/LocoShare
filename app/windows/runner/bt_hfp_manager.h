#ifndef RUNNER_BT_HFP_MANAGER_H_
#define RUNNER_BT_HFP_MANAGER_H_

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct BtPhoneInfo {
  std::string name;
  uint64_t address = 0;
  std::string address_hex;
  bool connected = false;
  bool authenticated = false;
};

struct BtHfpEvent {
  std::string type;  // "call_state", "audio_state", "rfcomm_state"
  std::string state;
  std::string number;
  std::string status_text;
  bool active = false;
  bool rfcomm_connected = false;
};

/// Native Windows Bluetooth Hands-Free Profile (HFP 0x111F) + WASAPI two-way
/// audio bridge. Runs entirely inside LocoShare without Phone Link.
class BtHfpManager {
 public:
  using EventCallback = std::function<void(const BtHfpEvent&)>;

  BtHfpManager();
  ~BtHfpManager();

  void SetEventCallback(EventCallback cb) { on_event_ = std::move(cb); }

  std::vector<BtPhoneInfo> ListPairedPhones();
  bool ConnectRfcomm(uint64_t bt_address, std::string* out_mode,
                     std::string* out_status);
  void DisconnectAll();

  bool Dial(const std::string& number);
  bool Answer();
  bool Hangup();

  /// Bridges `Microphone (<Phone> Hands-Free HF Audio)` -> PC default speaker
  /// and PC default mic -> `Speakers (<Phone> Hands-Free HF Audio)`.
  bool StartAudioBridge(const std::string& phone_name_hint,
                        std::string* out_status);
  void StopAudioBridge();
  void SetMuted(bool muted) { muted_.store(muted); }
  bool IsAudioBridgeActive() const { return audio_active_.load(); }
  bool IsRfcommConnected() const { return rfcomm_connected_.load(); }

 private:
  void RfcommLoop(uintptr_t sock_val);
  void SendAt(const std::string& cmd);
  void HandleAtLine(const std::string& line);
  void AudioBridgeLoop(std::string phone_name_hint);
  void Emit(const BtHfpEvent& ev);

  EventCallback on_event_;
  std::mutex sock_mu_;
  uintptr_t rfcomm_sock_ = ~static_cast<uintptr_t>(0);
  std::atomic<bool> rfcomm_running_{false};
  std::atomic<bool> rfcomm_connected_{false};
  std::thread rfcomm_thread_;

  int cind_call_idx_ = -1;
  int cind_callsetup_idx_ = -1;
  std::string last_caller_number_;

  std::atomic<bool> audio_running_{false};
  std::atomic<bool> audio_active_{false};
  std::atomic<bool> muted_{false};
  std::thread audio_thread_;
  bool wsa_initialized_ = false;
};

#endif  // RUNNER_BT_HFP_MANAGER_H_
