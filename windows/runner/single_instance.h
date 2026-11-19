#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>
#include <string>

// A session-wide application identity, independent of the release directory.
// Keep this object alive until the UI process exits.
class SingleInstance {
 public:
  enum class Result { primary, activated_existing, starting_existing, error };
  SingleInstance();
  ~SingleInstance();
  SingleInstance(const SingleInstance&) = delete;
  SingleInstance& operator=(const SingleInstance&) = delete;

  Result Acquire(DWORD startup_wait_ms = 5000);
  bool AttachWindow(HWND window);

 private:
  HWND FindExistingWindow();
  void Activate(HWND window);
  std::wstring mutex_name_;
  std::wstring property_name_;
  UINT activation_message_ = 0;
  HANDLE mutex_ = nullptr;
  HWND window_ = nullptr;
  DWORD error_ = ERROR_SUCCESS;
};

#endif  // RUNNER_SINGLE_INSTANCE_H_
