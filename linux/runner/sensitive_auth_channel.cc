#include "sensitive_auth_channel.h"

#include <polkit/polkit.h>

namespace {

constexpr const char* kShowCookieAction =
    "com.lancloud.lancloud.show-cookie";
constexpr const char* kExportCredentialsAction =
    "com.lancloud.lancloud.export-credentials";
constexpr const char* kRestoreCredentialsAction =
    "com.lancloud.lancloud.restore-credentials";

FlMethodChannel* g_channel = nullptr;
FlMethodCall* g_pending_call = nullptr;
GCancellable* g_pending_cancel = nullptr;

bool is_supported_action(const gchar* action_id) {
  return action_id != nullptr &&
         (g_strcmp0(action_id, kShowCookieAction) == 0 ||
          g_strcmp0(action_id, kExportCredentialsAction) == 0 ||
          g_strcmp0(action_id, kRestoreCredentialsAction) == 0);
}

void respond_error(FlMethodCall* method_call,
                   const gchar* code,
                   const gchar* message) {
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_error_response_new(code, message, nullptr));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to sensitive auth call: %s", error->message);
  }
}

void clear_pending(GCancellable* cancellable) {
  if (g_pending_cancel == cancellable) {
    g_clear_object(&g_pending_cancel);
    g_clear_object(&g_pending_call);
  }
}

void authorization_finished(GObject* source_object,
                            GAsyncResult* result,
                            gpointer user_data) {
  auto* authority = POLKIT_AUTHORITY(source_object);
  auto* cancellable = G_CANCELLABLE(user_data);
  FlMethodCall* method_call = g_pending_call;
  g_autoptr(GError) error = nullptr;
  g_autoptr(PolkitAuthorizationResult) authorization =
      polkit_authority_check_authorization_finish(
          authority, result, &error);

  if (method_call != nullptr) {
    if (error != nullptr) {
      if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
        respond_error(method_call, "canceled", "Authentication was canceled");
      } else {
        respond_error(method_call, "authError", error->message);
      }
    } else if (authorization == nullptr) {
      respond_error(method_call, "authError",
                    "Polkit returned no authorization result");
    } else if (polkit_authorization_result_get_is_challenge(authorization) &&
               !polkit_authorization_result_get_is_authorized(authorization)) {
      respond_error(method_call, "unavailable",
                    "No Polkit authentication agent is available");
    } else {
      g_autoptr(FlValue) authorized = fl_value_new_bool(
          polkit_authorization_result_get_is_authorized(authorization));
      g_autoptr(FlMethodResponse) response =
          FL_METHOD_RESPONSE(fl_method_success_response_new(authorized));
      g_autoptr(GError) response_error = nullptr;
      if (!fl_method_call_respond(method_call, response, &response_error)) {
        g_warning("Failed to respond to sensitive auth call: %s",
                  response_error->message);
      }
    }
  }

  clear_pending(cancellable);
  g_object_unref(cancellable);
  g_object_unref(authority);
}

void authenticate(FlMethodCall* method_call, const gchar* action_id) {
  if (!is_supported_action(action_id)) {
    respond_error(method_call, "authError", "Unsupported Polkit action");
    return;
  }
  if (g_pending_call != nullptr) {
    respond_error(method_call, "authError",
                  "Another authentication is already in progress");
    return;
  }

  g_autoptr(GError) error = nullptr;
  PolkitAuthority* authority = polkit_authority_get_sync(nullptr, &error);
  if (authority == nullptr || error != nullptr) {
    respond_error(method_call, "unavailable",
                  error != nullptr ? error->message
                                   : "Polkit authority is unavailable");
    g_clear_object(&authority);
    return;
  }

  g_autoptr(GDBusConnection) system_bus =
      g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &error);
  if (system_bus == nullptr || error != nullptr) {
    respond_error(method_call, "unavailable",
                  error != nullptr ? error->message
                                   : "System bus is unavailable");
    g_object_unref(authority);
    return;
  }
  const gchar* unique_name = g_dbus_connection_get_unique_name(system_bus);
  if (unique_name == nullptr) {
    respond_error(method_call, "unavailable", "System bus name is unavailable");
    g_object_unref(authority);
    return;
  }

  g_autoptr(PolkitSubject) subject = polkit_system_bus_name_new(unique_name);
  g_pending_cancel = g_cancellable_new();
  g_pending_call = FL_METHOD_CALL(g_object_ref(method_call));

  polkit_authority_check_authorization(
      authority, subject, action_id, nullptr,
      POLKIT_CHECK_AUTHORIZATION_FLAGS_ALLOW_USER_INTERACTION, g_pending_cancel,
      authorization_finished, g_object_ref(g_pending_cancel));
}

void method_call_cb(FlMethodChannel* channel,
                   FlMethodCall* method_call,
                   gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);

  if (g_strcmp0(method, "authenticate") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
      respond_error(method_call, "authError",
                    "Sensitive auth arguments are invalid");
      return;
    }
    FlValue* action = fl_value_lookup_string(args, "action");
    if (action == nullptr || fl_value_get_type(action) != FL_VALUE_TYPE_STRING) {
      respond_error(method_call, "authError", "Missing Polkit action");
      return;
    }
    authenticate(method_call, fl_value_get_string(action));
    return;
  }

  if (g_strcmp0(method, "cancel") == 0) {
    if (g_pending_cancel != nullptr) {
      g_cancellable_cancel(g_pending_cancel);
    }
    g_autoptr(FlValue) canceled =
        fl_value_new_bool(g_pending_cancel != nullptr);
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(canceled));
    g_autoptr(GError) error = nullptr;
    if (!fl_method_call_respond(method_call, response, &error)) {
      g_warning("Failed to respond to sensitive auth cancel: %s",
                error->message);
    }
    return;
  }

  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to sensitive auth method: %s", error->message);
  }
}

}  // namespace

void sensitive_auth_channel_setup(FlView* view) {
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(
      messenger, "lancloud/sensitive_auth", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, method_call_cb, nullptr,
                                            nullptr);
}

void sensitive_auth_channel_cancel() {
  if (g_pending_cancel != nullptr) {
    g_cancellable_cancel(g_pending_cancel);
  }
}

void sensitive_auth_channel_dispose() {
  sensitive_auth_channel_cancel();
  g_clear_object(&g_channel);
}
