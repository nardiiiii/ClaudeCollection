// Child processes that end together with everything they started. In C because the calls needed
// are macros or variadic functions, which Swift does not import.
#ifndef CPLATFORM_H
#define CPLATFORM_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    intptr_t input;   // to write to the child
    intptr_t output;  // to read from the child
    intptr_t errors;
    intptr_t process;
    intptr_t job;     // Windows only
    int64_t pid;
} cc_child;

// All of these return 0, or the error code of the system.
int cc_spawn_posix(cc_child *child, const char *program, char *const argv[], char *const envp[], const char *directory);
// UTF-8. `environment` is a sequence of "NAME=value" each followed by NUL, `environment_size` bytes in total.
int cc_spawn_windows(cc_child *child, const char *program, const char *command_line,
                     const char *environment, size_t environment_size, const char *directory, int ends_with_parent);

// Blocks. 0 at the end of the stream, negative on error.
int64_t cc_read(intptr_t handle, void *buffer, size_t size);
// Blocks until everything is written.
int cc_write(intptr_t handle, const void *buffer, size_t size);
void cc_close(intptr_t handle);
// Blocks until the child ends. Call it once.
int cc_wait(cc_child *child);
// Ends the child and what it started.
void cc_kill_tree(cc_child *child);
// Ends one process at once, as the Task Manager does.
void cc_kill_process(int64_t pid);
// Call when the child is over.
void cc_release(cc_child *child);

// Linux: descendants left without a parent come to this process, which can then end them.
void cc_adopt_orphans(void);
// The loss of the terminal or of a pipe must not end this process before it has cleaned up.
void cc_ignore_hangups(void);
// Linux: ends every remaining descendant of this process.
void cc_kill_descendants(void);

intptr_t cc_standard_input(void);
intptr_t cc_standard_output(void);
int64_t cc_current_pid(void);
// The path without links, allocated with malloc; NULL on error. Windows only.
char *cc_real_path(const char *path);
// Windows only: 1 for symbolic links and junctions, 0 for everything else, files kept online included.
int cc_is_link(const char *path);

typedef struct {
    int is_directory; // links and junctions included
    int is_hidden;
    int64_t size;
    double modified;  // seconds since 1970
} cc_file_facts;
// Windows only. 0, or -1 if the file cannot be examined.
int cc_get_file_facts(const char *path, cc_file_facts *facts);
// Windows only: what a folder holds, each as one byte with its kind, the name and NUL; then an empty one.
// Asking for the kind of each file separately takes many times longer. Allocated with malloc; NULL on error.
enum { CC_DIRECTORY = 1, CC_HIDDEN = 2, CC_LINK = 4, CC_ENTRY = 64 };
char *cc_list_folder(const char *path);
// Windows only: the PATH saved in the settings of the system and of the user, as it is now. Allocated with malloc; NULL on error.
char *cc_saved_path(void);
#endif
