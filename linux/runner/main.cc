#include "my_application.h"
#include "trickster_log.h"

int main(int argc, char** argv) {
  // First action: a GTK/GDK/Wayland warning before the Dart isolate starts
  // must still reach the bounded runtime log.
  trickster_install_native_logging();
  g_autoptr(MyApplication) app = my_application_new(argc, argv);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
