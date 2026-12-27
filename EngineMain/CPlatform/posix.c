#ifndef _WIN32
#define _GNU_SOURCE
#include "cplatform.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <dirent.h>
#include <sys/prctl.h>
#endif

static int make_pipe(int ends[2]) {
#ifdef __linux__
    return pipe2(ends, O_CLOEXEC) == 0 ? 0 : errno;
#else
    if (pipe(ends) != 0) return errno;
    fcntl(ends[0], F_SETFD, FD_CLOEXEC);
    fcntl(ends[1], F_SETFD, FD_CLOEXEC);
    return 0;
#endif
}

int cc_spawn_posix(cc_child *child, const char *program, char *const argv[], char *const envp[], const char *directory) {
    int in[2] = {-1, -1}, out[2] = {-1, -1}, err[2] = {-1, -1};
    int result = make_pipe(in);
    if (!result) result = make_pipe(out);
    if (!result) result = make_pipe(err);
    if (!result) {
        posix_spawn_file_actions_t actions;
        posix_spawnattr_t attributes;
        posix_spawn_file_actions_init(&actions);
        posix_spawnattr_init(&attributes);
        posix_spawn_file_actions_adddup2(&actions, in[0], 0);
        posix_spawn_file_actions_adddup2(&actions, out[1], 1);
        posix_spawn_file_actions_adddup2(&actions, err[1], 2);
#ifdef __APPLE__
        result = posix_spawn_file_actions_addchdir(&actions, directory);
#else
        result = posix_spawn_file_actions_addchdir_np(&actions, directory);
#endif
        // Signals ignored here would stay ignored in the child.
        sigset_t defaults, none;
        sigemptyset(&defaults);
        sigaddset(&defaults, SIGPIPE);
        sigaddset(&defaults, SIGHUP);
        sigemptyset(&none);
        posix_spawnattr_setsigdefault(&attributes, &defaults);
        posix_spawnattr_setsigmask(&attributes, &none);
        posix_spawnattr_setpgroup(&attributes, 0);
        posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK);
        pid_t pid = 0;
        if (!result) result = posix_spawn(&pid, program, &actions, &attributes, argv, envp);
        posix_spawn_file_actions_destroy(&actions);
        posix_spawnattr_destroy(&attributes);
        if (!result) {
            close(in[0]); close(out[1]); close(err[1]);
            *child = (cc_child){ in[1], out[0], err[0], pid, 0, pid };
            return 0;
        }
    }
    int all[] = { in[0], in[1], out[0], out[1], err[0], err[1] };
    for (int i = 0; i < 6; i++) if (all[i] >= 0) close(all[i]);
    return result;
}

int cc_spawn_windows(cc_child *child, const char *program, const char *command_line,
                     const char *environment, size_t environment_size, const char *directory, int ends_with_parent) {
    return ENOSYS;
}

int64_t cc_read(intptr_t handle, void *buffer, size_t size) {
    ssize_t n;
    do { n = read((int)handle, buffer, size); } while (n < 0 && errno == EINTR);
    return n;
}

int cc_write(intptr_t handle, const void *buffer, size_t size) {
    const char *next = buffer;
    while (size > 0) {
        ssize_t n = write((int)handle, next, size);
        if (n < 0) { if (errno == EINTR) continue; return errno; }
        next += n;
        size -= (size_t)n;
    }
    return 0;
}

void cc_close(intptr_t handle) { close((int)handle); }

int cc_wait(cc_child *child) {
    int status = 0;
    pid_t r;
    do { r = waitpid((pid_t)child->process, &status, 0); } while (r < 0 && errno == EINTR);
    if (r < 0) return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

void cc_kill_tree(cc_child *child) { if (child->process > 0) kill(-(pid_t)child->process, SIGKILL); }
void cc_kill_process(int64_t pid) { if (pid > 0) kill((pid_t)pid, SIGKILL); }
void cc_release(cc_child *child) { (void)child; }

void cc_adopt_orphans(void) {
#ifdef __linux__
    prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0);
#endif
}

void cc_ignore_hangups(void) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
}

#ifdef __linux__
static pid_t parent_of(pid_t pid) {
    char path[64], line[512];
    snprintf(path, sizeof path, "/proc/%d/stat", (int)pid);
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    size_t n = fread(line, 1, sizeof line - 1, f);
    fclose(f);
    line[n] = 0;
    // The name, in parentheses, may contain anything.
    char *end = strrchr(line, ')');
    int parent = -1;
    char state;
    if (!end || sscanf(end + 1, " %c %d", &state, &parent) != 2 || state == 'Z') return -1;
    return parent;
}

static int is_descendant(pid_t pid) {
    pid_t self = getpid();
    for (int depth = 0; pid > 1 && depth < 256; depth++) {
        pid = parent_of(pid);
        if (pid == self) return 1;
    }
    return 0;
}
#endif

void cc_kill_descendants(void) {
#ifdef __linux__
    // A process may start another one while this runs: go on until none is left.
    for (int round = 0; round < 50; round++) {
        int found = 0;
        DIR *proc = opendir("/proc");
        if (!proc) return;
        struct dirent *entry;
        while ((entry = readdir(proc))) {
            pid_t pid = (pid_t)atoi(entry->d_name);
            if (pid > 1 && is_descendant(pid)) { kill(pid, SIGKILL); found = 1; }
        }
        closedir(proc);
        while (waitpid(-1, NULL, WNOHANG) > 0) {}
        if (!found) return;
        usleep(20000);
    }
#endif
}

intptr_t cc_standard_input(void) { return 0; }
intptr_t cc_standard_output(void) { return 1; }
int64_t cc_current_pid(void) { return getpid(); }
char *cc_real_path(const char *path) { return realpath(path, NULL); }
int cc_is_link(const char *path) { (void)path; return 0; }
int cc_get_file_facts(const char *path, cc_file_facts *facts) { (void)path; (void)facts; return -1; }
char *cc_list_folder(const char *path) { (void)path; return NULL; }
char *cc_saved_path(void) { return NULL; }
#endif
