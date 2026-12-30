#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kLocoShareAumid[] = L"Narotech.LocoShare";

void EnsureStartMenuShortcutWithAumid() {
  wchar_t exe_path[MAX_PATH] = {};
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return;
  }
  std::wstring exe_dir(exe_path);
  const auto last_sep = exe_dir.find_last_of(L"\\/");
  if (last_sep != std::wstring::npos) {
    exe_dir = exe_dir.substr(0, last_sep);
  }

  PWSTR programs_path = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_Programs, 0, nullptr,
                                    &programs_path))) {
    return;
  }
  std::wstring folder = std::wstring(programs_path) + L"\\LocoShare";
  ::CoTaskMemFree(programs_path);
  ::CreateDirectoryW(folder.c_str(), nullptr);
  std::wstring shortcut_path = folder + L"\\LocoShare.lnk";

  IShellLinkW* shell_link = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&shell_link)))) {
    return;
  }

  IPersistFile* persist_file = nullptr;
  if (SUCCEEDED(shell_link->QueryInterface(IID_PPV_ARGS(&persist_file)))) {
    // Load existing shortcut if present, otherwise initialize a new one.
    persist_file->Load(shortcut_path.c_str(), STGM_READWRITE);
    shell_link->SetPath(exe_path);
    shell_link->SetWorkingDirectory(exe_dir.c_str());
    shell_link->SetIconLocation(exe_path, 0);
    shell_link->SetDescription(L"LocoShare by Narotech India");

    IPropertyStore* prop_store = nullptr;
    if (SUCCEEDED(shell_link->QueryInterface(IID_PPV_ARGS(&prop_store)))) {
      PROPVARIANT prop_var;
      ::PropVariantInit(&prop_var);
      prop_var.vt = VT_LPWSTR;
      prop_var.pwszVal = const_cast<LPWSTR>(kLocoShareAumid);
      prop_store->SetValue(PKEY_AppUserModel_ID, prop_var);
      prop_store->Commit();
      prop_store->Release();
    }

    persist_file->Save(shortcut_path.c_str(), TRUE);
    persist_file->Release();
  }
  shell_link->Release();
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Required for unpackaged Windows 10/11 desktop Toast notifications.
  ::SetCurrentProcessExplicitAppUserModelID(kLocoShareAumid);
  EnsureStartMenuShortcutWithAumid();

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Forward locoshare://call/... protocol URIs without holding the single-instance lock.
  bool is_protocol_uri = false;
  for (const auto& arg : command_line_arguments) {
    if (arg.rfind("locoshare://call/", 0) == 0) {
      is_protocol_uri = true;
      break;
    }
  }

  HANDLE single_instance_mutex = nullptr;
  if (!is_protocol_uri) {
    single_instance_mutex = ::CreateMutexW(
        nullptr, TRUE, L"Local\\Narotech_LocoShare_SingleInstance");
    if (single_instance_mutex != nullptr &&
        ::GetLastError() == ERROR_ALREADY_EXISTS) {
      HWND existing =
          ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"LocoShare");
      if (existing != nullptr) {
        const UINT wake_msg =
            ::RegisterWindowMessageW(L"Narotech.LocoShare.ShowWindow");
        ::PostMessageW(existing, wake_msg, 0, 0);
        if (::IsIconic(existing)) {
          ::ShowWindow(existing, SW_RESTORE);
        } else {
          ::ShowWindow(existing, SW_SHOW);
        }
        ::SetForegroundWindow(existing);
      }
      ::CloseHandle(single_instance_mutex);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"LocoShare", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
