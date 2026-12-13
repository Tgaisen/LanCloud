#ifndef RUNNER_SENSITIVE_AUTH_CHANNEL_H_
#define RUNNER_SENSITIVE_AUTH_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

/// 注册 Linux 敏感操作认证方法通道。
void sensitive_auth_channel_setup(FlView* view);

/// 取消当前等待中的 Polkit 认证；没有认证时无操作。
void sensitive_auth_channel_cancel();

/// 释放方法通道并取消尚未完成的认证。
void sensitive_auth_channel_dispose();

#endif  // RUNNER_SENSITIVE_AUTH_CHANNEL_H_
