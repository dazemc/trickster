#ifndef RUNNER_TRICKSTER_LOG_H_
#define RUNNER_TRICKSTER_LOG_H_

// Installs the GLib/GDK/Wayland log sink. It appends WARNING, CRITICAL, and
// ERROR records to the same bounded file the Dart logger writes, so a release
// launch whose stderr is discarded still leaves a trace. Idempotent.
void trickster_install_native_logging();

#endif  // RUNNER_TRICKSTER_LOG_H_
