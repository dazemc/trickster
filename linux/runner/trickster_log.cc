#include "trickster_log.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdarg>
#include <ctime>

#include <glib.h>
#include <glib/gstdio.h>
#include <wayland-client-core.h>

namespace {

constexpr gsize kMaxBytes = 1024 * 1024;

// The selected append target, or nullptr when every candidate was unwritable.
// Guarded by g_path_mutex for readers; written once during install.
GMutex g_path_mutex;
char* g_log_path = nullptr;

// The writer must never recurse through g_log: a nested record would deadlock
// on the mutex or loop. thread_local keeps the guard correct per thread.
thread_local bool g_in_writer = false;

const char* nonempty_env(const char* name) {
  const char* value = g_getenv(name);
  return (value != nullptr && value[0] != '\0') ? value : nullptr;
}

char* absolute_path(const char* path) {
  if (g_path_is_absolute(path)) {
    return g_canonicalize_filename(path, nullptr);
  }
  char* cwd = g_get_current_dir();
  char* joined = g_build_filename(cwd, path, nullptr);
  char* absolute = g_canonicalize_filename(joined, nullptr);
  g_free(cwd);
  g_free(joined);
  return absolute;
}

// The primary path mirrors lib/src/logging.dart exactly:
// TRICKSTER_LOG_FILE, then $XDG_STATE_HOME/trickster/trickster.log, then
// $HOME/.local/state/trickster/trickster.log.
char* primary_path() {
  const char* override_path = nonempty_env("TRICKSTER_LOG_FILE");
  if (override_path != nullptr) {
    return absolute_path(override_path);
  }
  const char* state_home = nonempty_env("XDG_STATE_HOME");
  if (state_home != nullptr) {
    char* joined =
        g_build_filename(state_home, "trickster", "trickster.log", nullptr);
    char* absolute = absolute_path(joined);
    g_free(joined);
    return absolute;
  }
  const char* home = nonempty_env("HOME");
  if (home != nullptr) {
    char* joined = g_build_filename(home, ".local", "state", "trickster",
                                    "trickster.log", nullptr);
    char* absolute = absolute_path(joined);
    g_free(joined);
    return absolute;
  }
  char* cwd = g_get_current_dir();
  char* joined = g_build_filename(cwd, ".local", "state", "trickster",
                                  "trickster.log", nullptr);
  char* absolute = absolute_path(joined);
  g_free(cwd);
  g_free(joined);
  return absolute;
}

GPtrArray* candidate_paths() {
  GPtrArray* paths = g_ptr_array_new_with_free_func(g_free);
  g_ptr_array_add(paths, primary_path());

  const char* runtime_dir = nonempty_env("XDG_RUNTIME_DIR");
  if (runtime_dir != nullptr) {
    char* joined = g_build_filename(runtime_dir, "trickster.log", nullptr);
    g_ptr_array_add(paths, absolute_path(joined));
    g_free(joined);
  }

  const char* tmp_dir = nonempty_env("TMPDIR");
  if (tmp_dir == nullptr) {
    tmp_dir = "/tmp";
  }
  char* joined = g_build_filename(tmp_dir, "trickster.log", nullptr);
  g_ptr_array_add(paths, absolute_path(joined));
  g_free(joined);
  return paths;
}

bool openable(const char* path) {
  char* directory = g_path_get_dirname(path);
  const int made = g_mkdir_with_parents(directory, 0755);
  const bool directory_ok =
      (made == 0 || errno == EEXIST) && access(directory, W_OK | X_OK) == 0;
  g_free(directory);
  if (!directory_ok) {
    return false;
  }
  // Do not create the file here: --help/--version must stay silent. An
  // existing read-only file is still detected so the fallback runs.
  if (g_file_test(path, G_FILE_TEST_EXISTS)) {
    return access(path, W_OK) == 0;
  }
  return true;
}

char* select_path() {
  g_autoptr(GPtrArray) paths = candidate_paths();
  for (guint index = 0; index < paths->len; index++) {
    auto* path = static_cast<char*>(g_ptr_array_index(paths, index));
    if (openable(path)) {
      return g_strdup(path);
    }
  }
  return nullptr;  // stderr only; an error is never silently dropped
}

void rotate_if_needed(const char* path, gsize incoming_bytes) {
  struct stat info;
  if (stat(path, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size <= 0) {
    return;
  }
  if (static_cast<guint64>(info.st_size) + incoming_bytes <= kMaxBytes) {
    return;
  }
  char* backup = g_strconcat(path, ".1", nullptr);
  // rename() replaces the previous backup atomically on POSIX.
  if (g_rename(path, backup) != 0) {
    g_unlink(backup);
    g_rename(path, backup);
  }
  g_free(backup);
}

void utc_timestamp(char* out, gsize size) {
  const gint64 now = g_get_real_time();
  const time_t seconds = static_cast<time_t>(now / G_USEC_PER_SEC);
  const long micros = static_cast<long>(now % G_USEC_PER_SEC);
  struct tm parts;
  gmtime_r(&seconds, &parts);
  char base[32];
  strftime(base, sizeof base, "%Y-%m-%dT%H:%M:%S", &parts);
  g_snprintf(out, size, "%s.%06ldZ", base, micros);
}

GString* format_record(const char* level, const char* domain,
                       const char* message) {
  char stamp[40];
  utc_timestamp(stamp, sizeof stamp);
  GString* line = g_string_new(nullptr);
  g_string_append_printf(line, "%s [native] %s ", stamp, level);
  if (domain != nullptr && domain[0] != '\0') {
    g_string_append_printf(line, "%s: ", domain);
  }
  g_string_append(line, message);
  if (line->len == 0 || line->str[line->len - 1] != '\n') {
    g_string_append_c(line, '\n');
  }
  return line;
}

void append_to_file(const char* path, const char* data, gsize length) {
  if (path == nullptr) {
    return;
  }
  rotate_if_needed(path, length);
  const int fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0) {
    return;
  }
  // One O_APPEND write per record: Dart and native never truncate or
  // interleave each other's lines. A short write is not retried so one record
  // stays one write.
  const ssize_t written = write(fd, data, length);
  (void)written;
  close(fd);
}

void emit(const char* level, const char* domain, const char* message) {
  g_autoptr(GString) line = format_record(level, domain, message);
  g_mutex_lock(&g_path_mutex);
  append_to_file(g_log_path, line->str, line->len);
  g_mutex_unlock(&g_path_mutex);
  // stderr remains an additional sink. File failure never loses the record.
  const ssize_t written = write(STDERR_FILENO, line->str, line->len);
  (void)written;
}

const char* field_string(const GLogField* fields, gsize count, const char* key) {
  for (gsize index = 0; index < count; index++) {
    if (g_strcmp0(fields[index].key, key) == 0) {
      // MESSAGE and GLIB_DOMAIN are text fields; GLib always supplies a
      // trailing NUL for them, whether length is -1 or the byte count.
      return static_cast<const char*>(fields[index].value);
    }
  }
  return nullptr;
}

GLogWriterOutput writer(GLogLevelFlags level, const GLogField* fields,
                        gsize count, gpointer /* user_data */) {
  const char* level_name = nullptr;
  if ((level & (G_LOG_LEVEL_ERROR | G_LOG_LEVEL_CRITICAL)) != 0) {
    level_name = "ERROR";
  } else if ((level & G_LOG_LEVEL_WARNING) != 0) {
    level_name = "WARN";
  } else {
    // MESSAGE, INFO, and DEBUG are not errors; keep the file quiet.
    return G_LOG_WRITER_HANDLED;
  }
  if (g_in_writer) {
    return G_LOG_WRITER_HANDLED;
  }
  const char* message = field_string(fields, count, "MESSAGE");
  if (message == nullptr) {
    return G_LOG_WRITER_HANDLED;
  }
  const char* domain = field_string(fields, count, "GLIB_DOMAIN");
  g_in_writer = true;
  emit(level_name, domain, message);
  g_in_writer = false;
  return G_LOG_WRITER_HANDLED;
}

// libwayland writes through wl_log rather than g_log; route its warnings to
// the same file so a protocol or display fault is not lost.
void wayland_writer(const char* format, va_list arguments) {
  if (g_in_writer) {
    return;
  }
  char* message = g_strdup_vprintf(format, arguments);
  g_in_writer = true;
  emit("WARN", "wayland", message);
  g_in_writer = false;
  g_free(message);
}

}  // namespace

void trickster_install_native_logging() {
  static bool installed = false;
  if (installed) {
    return;
  }
  installed = true;

  g_mutex_init(&g_path_mutex);
  g_log_path = select_path();
  if (g_log_path != nullptr) {
    // Rotate a log left over the cap before this launch appends to it.
    rotate_if_needed(g_log_path, 0);
  }
  g_log_set_writer_func(writer, nullptr, nullptr);
  wl_log_set_handler_client(wayland_writer);
}
