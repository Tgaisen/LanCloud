#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* link_channel;
  gchar* pending_link;
  gboolean link_channel_ready;
  FlMethodChannel* share_inbox_channel;
  GPtrArray* pending_files;
  gboolean share_inbox_ready;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void my_application_dispatch_link(MyApplication* self,
                                         const gchar* uri) {
  g_autoptr(FlValue) link = fl_value_new_string(uri);
  fl_method_channel_invoke_method(self->link_channel, "link", link, nullptr,
                                  nullptr, nullptr);
}

static void my_application_queue_link(MyApplication* self, const gchar* uri) {
  if (uri == nullptr || *uri == '\0') {
    return;
  }
  if (self->link_channel != nullptr && self->link_channel_ready) {
    my_application_dispatch_link(self, uri);
    return;
  }
  if (self->pending_link == nullptr) {
    self->pending_link = g_strdup(uri);
  }
}

static void link_method_call_cb(FlMethodChannel* channel,
                                FlMethodCall* method_call,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "getInitialLink") == 0) {
    g_autoptr(FlValue) result = self->pending_link == nullptr
                                    ? fl_value_new_null()
                                    : fl_value_new_string(self->pending_link);
    g_clear_pointer(&self->pending_link, g_free);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "ready") == 0) {
    self->link_channel_ready = TRUE;
    if (self->pending_link != nullptr) {
      g_autofree gchar* pending_link = g_steal_pointer(&self->pending_link);
      my_application_dispatch_link(self, pending_link);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (g_strcmp0(method, "detach") == 0) {
    self->link_channel_ready = FALSE;
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to link method call: %s", error->message);
  }
}

static void my_application_setup_link_channel(MyApplication* self,
                                              FlView* view) {
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->link_channel = fl_method_channel_new(
      messenger, "lancloud/links", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->link_channel, link_method_call_cb, self, nullptr);
}

static FlValue* my_application_files_value(GPtrArray* files) {
  FlValue* result = fl_value_new_list();
  for (guint i = 0; i < files->len; i++) {
    fl_value_append_take(
        result, fl_value_new_string(static_cast<const gchar*>(files->pdata[i])));
  }
  return result;
}

static void my_application_dispatch_files(MyApplication* self) {
  if (self->pending_files->len == 0) {
    return;
  }
  g_autoptr(FlValue) files = my_application_files_value(self->pending_files);
  g_ptr_array_set_size(self->pending_files, 0);
  fl_method_channel_invoke_method(self->share_inbox_channel, "files", files,
                                  nullptr, nullptr, nullptr);
}

static void my_application_queue_file(MyApplication* self,
                                      const gchar* path) {
  if (path == nullptr || *path == '\0') {
    return;
  }
  g_ptr_array_add(self->pending_files, g_strdup(path));
  if (self->share_inbox_channel != nullptr && self->share_inbox_ready) {
    my_application_dispatch_files(self);
  }
}

static void share_inbox_method_call_cb(FlMethodChannel* channel,
                                       FlMethodCall* method_call,
                                       gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "getInitialFiles") == 0) {
    g_autoptr(FlValue) result = my_application_files_value(self->pending_files);
    g_ptr_array_set_size(self->pending_files, 0);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "ready") == 0) {
    self->share_inbox_ready = TRUE;
    my_application_dispatch_files(self);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (g_strcmp0(method, "detach") == 0) {
    self->share_inbox_ready = FALSE;
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to share inbox method call: %s",
              error->message);
  }
}

static void my_application_setup_share_inbox_channel(MyApplication* self,
                                                      FlView* view) {
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->share_inbox_channel = fl_method_channel_new(
      messenger, "lancloud/share_inbox", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->share_inbox_channel, share_inbox_method_call_cb, self, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "蓝云");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  my_application_setup_link_channel(self, view);
  my_application_setup_share_inbox_channel(self, view);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::command_line.
static gint my_application_command_line(
    GApplication* application,
    GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  int argc = 0;
  g_auto(GStrv) arguments =
      g_application_command_line_get_arguments(command_line, &argc);

  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  if (argc > 1) {
    self->dart_entrypoint_arguments = g_strdupv(arguments + 1);
  }

  g_application_activate(application);

  for (int i = 1; i < argc; i++) {
    g_autofree gchar* scheme = g_uri_parse_scheme(arguments[i]);
    if (scheme != nullptr &&
        (g_ascii_strcasecmp(scheme, "http") == 0 ||
         g_ascii_strcasecmp(scheme, "https") == 0)) {
      my_application_queue_link(self, arguments[i]);
      continue;
    }
    g_autoptr(GFile) file =
        g_application_command_line_create_file_for_arg(command_line,
                                                       arguments[i]);
    g_autofree gchar* path = g_file_get_path(file);
    if (path != nullptr && g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
      my_application_queue_file(self, path);
    }
  }

  return 0;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->link_channel);
  g_clear_pointer(&self->pending_link, g_free);
  g_clear_object(&self->share_inbox_channel);
  g_clear_pointer(&self->pending_files, g_ptr_array_unref);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->pending_files = g_ptr_array_new_with_free_func(g_free);
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
