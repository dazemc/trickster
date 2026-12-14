#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_argv_is_settings:
 * @argc: the process argument count.
 * @argv: the process arguments.
 *
 * Whether these arguments select settings mode: an explicit `--settings` or
 * the `trickster-settings` program name.
 *
 * Returns: %TRUE for the settings application, %FALSE for the bar.
 */
gboolean my_application_argv_is_settings(int argc, char** argv);

/**
 * my_application_new:
 * @argc: the process argument count.
 * @argv: the process arguments.
 *
 * Creates a new Flutter-based application. The mode read from @argv picks the
 * GTK application id: the bar stays non-unique, the settings window registers
 * under its own id so a second launch activates the live instance.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(int argc, char** argv);

#endif  // FLUTTER_MY_APPLICATION_H_
