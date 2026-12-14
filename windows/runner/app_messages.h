#ifndef RUNNER_APP_MESSAGES_H_
#define RUNNER_APP_MESSAGES_H_

#include <windows.h>

inline constexpr UINT kTrayCallbackMsg = WM_APP + 101;
inline constexpr UINT kTrayRestoreMsg = WM_APP + 102;
inline constexpr UINT kCameraCallbackMsg = WM_APP + 103;
inline constexpr UINT kMediaCallbackMsg = WM_APP + 104;

#endif  // RUNNER_APP_MESSAGES_H_
