#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "sensitive_auth_channel.h"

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

constexpr int kDefaultWindowWidth = 856;
constexpr int kDefaultWindowHeight = 620;
constexpr int kMinWindowWidth = 425;
constexpr int kMinWindowHeight = 445;

static const gchar* my_application_display_name() {
  const gchar* const* languages = g_get_language_names();
  for (int i = 0; languages[i] != nullptr; i++) {
    if (g_str_has_prefix(languages[i], "zh")) {
      return "蓝云";
    }
  }
  return "LanCloud";
}

static void my_application_set_window_icon(GtkWindow* window) {
  gtk_window_set_icon_name(window, APPLICATION_ID);
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return;
  }
  g_autofree gchar* executable_dir = g_path_get_dirname(executable);
  g_autofree gchar* icon_path = g_build_filename(
      executable_dir, "share", "icons", "hicolor", "scalable", "apps",
      APPLICATION_ID ".svg", nullptr);
  if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR)) {
    g_autoptr(GError) error = nullptr;
    gtk_window_set_icon_from_file(window, icon_path, &error);
  }
}

static void my_application_set_min_size(GtkWindow* window, GtkWidget* content) {
  GdkGeometry geometry = {};
  geometry.min_width = kMinWindowWidth;
  geometry.min_height = kMinWindowHeight;
  gtk_window_set_geometry_hints(
      window, GTK_WIDGET(window), &geometry, GDK_HINT_MIN_SIZE);
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk_window != nullptr) {
    gdk_window_set_geometry_hints(gdk_window, &geometry, GDK_HINT_MIN_SIZE);
  }
  gtk_widget_set_size_request(
      content, kMinWindowWidth, kMinWindowHeight);
  gtk_widget_queue_resize(content);
  gtk_widget_queue_resize(GTK_WIDGET(window));
}

static gboolean my_application_configure_event(GtkWidget* widget,
                                               GdkEvent* event,
                                               gpointer user_data) {
  auto* configure = reinterpret_cast<GdkEventConfigure*>(event);
  if (configure->width >= kMinWindowWidth &&
      configure->height >= kMinWindowHeight) {
    return GDK_EVENT_PROPAGATE;
  }
  gtk_window_resize(GTK_WINDOW(widget),
                    configure->width < kMinWindowWidth ? kMinWindowWidth
                                                       : configure->width,
                    configure->height < kMinWindowHeight ? kMinWindowHeight
                                                         : configure->height);
  return GDK_EVENT_STOP;
}

static gboolean my_application_apply_min_size_idle(gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  GtkWidget* content = gtk_bin_get_child(GTK_BIN(window));
  if (content != nullptr) {
    my_application_set_min_size(window, content);
  }
  g_object_unref(window);
  return G_SOURCE_REMOVE;
}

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
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(view));
  gtk_widget_show(window);
  g_idle_add(my_application_apply_min_size_idle, g_object_ref(window));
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
  int default_width = kDefaultWindowWidth;
  int default_height = kDefaultWindowHeight;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  if (monitor != nullptr) {
    GdkRectangle workarea = {};
    gdk_monitor_get_workarea(monitor, &workarea);
    if (default_width > workarea.width) default_width = workarea.width;
    if (default_height > workarea.height) default_height = workarea.height;
  }
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);
  gtk_window_set_default_size(window, default_width, default_height);
  g_signal_connect(
      window, "configure-event",
      G_CALLBACK(my_application_configure_event), nullptr);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, g_get_application_name());
  my_application_set_window_icon(window);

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
  GtkWidget* content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_box_pack_start(GTK_BOX(content), GTK_WIDGET(view), TRUE, TRUE, 0);
  gtk_widget_show(content);
  gtk_container_add(GTK_CONTAINER(window), content);

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  my_application_setup_link_channel(self, view);
  my_application_setup_share_inbox_channel(self, view);
  sensitive_auth_channel_setup(view);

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
  sensitive_auth_channel_dispose();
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
  g_set_application_name(my_application_display_name());

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
