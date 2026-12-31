#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#ifndef UNICODE
#define UNICODE
#endif
#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#pragma comment(lib, "advapi32.lib")
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "cplatform.h"

// NULL on error; the caller frees it.
static wchar_t *wide(const char *text, int size, int *length) {
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, size, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t *w = calloc((size_t)n + 2, sizeof(wchar_t)); // two more NULs, for environment blocks
    if (w) MultiByteToWideChar(CP_UTF8, 0, text, size, w, n);
    if (length) *length = n;
    return w;
}

static void close_if_open(HANDLE h) { if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h); }

int cc_spawn_posix(cc_child *child, const char *program, char *const argv[], char *const envp[], const char *directory) {
    return ERROR_CALL_NOT_IMPLEMENTED;
}

int cc_spawn_windows(cc_child *child, const char *program, const char *command_line,
                     const char *environment, size_t environment_size, const char *directory, int ends_with_parent) {
    HANDLE in[2] = {0}, out[2] = {0}, err[2] = {0}, job = NULL;
    LPPROC_THREAD_ATTRIBUTE_LIST list = NULL;
    BOOL listReady = FALSE, ok = FALSE;
    DWORD error = 0;
    wchar_t *wProgram = wide(program, -1, NULL), *wLine = wide(command_line, -1, NULL), *wDirectory = wide(directory, -1, NULL);
    wchar_t *wEnvironment = environment_size ? wide(environment, (int)environment_size, NULL) : calloc(2, sizeof(wchar_t));
    if (!wProgram || !wLine || !wDirectory || !wEnvironment) { error = ERROR_NO_UNICODE_TRANSLATION; goto done; }

    SECURITY_ATTRIBUTES inherit = { sizeof inherit, NULL, TRUE };
    // Only the child's three ends are inherited, through the list below.
    if (!CreatePipe(&in[0], &in[1], &inherit, 0) || !CreatePipe(&out[0], &out[1], &inherit, 0) || !CreatePipe(&err[0], &err[1], &inherit, 0)
        || !SetHandleInformation(in[1], HANDLE_FLAG_INHERIT, 0) || !SetHandleInformation(out[0], HANDLE_FLAG_INHERIT, 0)
        || !SetHandleInformation(err[0], HANDLE_FLAG_INHERIT, 0)) { error = GetLastError(); goto done; }

    // Closing the last handle of the job, even because this process was killed, ends all its processes.
    job = CreateJobObjectW(NULL, NULL);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
    memset(&limits, 0, sizeof limits);
    limits.BasicLimitInformation.LimitFlags = ends_with_parent ? JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE : 0;
    if (!job || !SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof limits)) { error = GetLastError(); goto done; }

    SIZE_T size = 0;
    InitializeProcThreadAttributeList(NULL, 2, 0, &size);
    list = malloc(size);
    if (!list) { error = ERROR_NOT_ENOUGH_MEMORY; goto done; }
    listReady = InitializeProcThreadAttributeList(list, 2, 0, &size);
    HANDLE inherited[] = { in[0], out[1], err[1] };
    // The child is in the job from its first instruction: it cannot start anything outside it.
    if (!listReady
        || !UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited, sizeof inherited, NULL, NULL)
        || !UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST, &job, sizeof job, NULL, NULL)) { error = GetLastError(); goto done; }

    STARTUPINFOEXW startup;
    memset(&startup, 0, sizeof startup);
    startup.StartupInfo.cb = sizeof startup;
    startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    startup.StartupInfo.hStdInput = in[0];
    startup.StartupInfo.hStdOutput = out[1];
    startup.StartupInfo.hStdError = err[1];
    startup.lpAttributeList = list;
    PROCESS_INFORMATION info;
    ok = CreateProcessW(wProgram, wLine, NULL, NULL, TRUE,
                        CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT,
                        wEnvironment, wDirectory, &startup.StartupInfo, &info);
    if (!ok) { error = GetLastError(); goto done; }
    CloseHandle(info.hThread);
    child->input = (intptr_t)in[1];
    child->output = (intptr_t)out[0];
    child->errors = (intptr_t)err[0];
    child->process = (intptr_t)info.hProcess;
    child->job = (intptr_t)job;
    child->pid = info.dwProcessId;

done:
    if (listReady) DeleteProcThreadAttributeList(list);
    free(list);
    free(wProgram); free(wLine); free(wDirectory); free(wEnvironment);
    close_if_open(in[0]); close_if_open(out[1]); close_if_open(err[1]);
    if (!ok) { close_if_open(in[1]); close_if_open(out[0]); close_if_open(err[0]); close_if_open(job); }
    return ok ? 0 : (error ? (int)error : ERROR_GEN_FAILURE);
}

int64_t cc_read(intptr_t handle, void *buffer, size_t size) {
    DWORD n = 0;
    if (ReadFile((HANDLE)handle, buffer, (DWORD)(size > 0x40000000 ? 0x40000000 : size), &n, NULL)) return n;
    return GetLastError() == ERROR_BROKEN_PIPE ? 0 : -1;
}

int cc_write(intptr_t handle, const void *buffer, size_t size) {
    const char *next = buffer;
    while (size > 0) {
        DWORD n = 0;
        if (!WriteFile((HANDLE)handle, next, (DWORD)(size > 0x10000 ? 0x10000 : size), &n, NULL)) return (int)GetLastError();
        next += n;
        size -= n;
    }
    return 0;
}

void cc_close(intptr_t handle) { CloseHandle((HANDLE)handle); }

int cc_wait(cc_child *child) {
    WaitForSingleObject((HANDLE)child->process, INFINITE);
    DWORD code = 0;
    GetExitCodeProcess((HANDLE)child->process, &code);
    return (int)code;
}

void cc_kill_tree(cc_child *child) { if (child->job) TerminateJobObject((HANDLE)child->job, 1); }

void cc_kill_process(int64_t pid) {
    HANDLE h = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
    if (h) { TerminateProcess(h, 1); CloseHandle(h); }
}

void cc_release(cc_child *child) {
    close_if_open((HANDLE)child->process);
    close_if_open((HANDLE)child->job);
    child->process = child->job = 0;
}

void cc_adopt_orphans(void) {}
void cc_ignore_hangups(void) {}
void cc_kill_descendants(void) {}
intptr_t cc_standard_input(void) { return (intptr_t)GetStdHandle(STD_INPUT_HANDLE); }
intptr_t cc_standard_output(void) { return (intptr_t)GetStdHandle(STD_OUTPUT_HANDLE); }
int64_t cc_current_pid(void) { return GetCurrentProcessId(); }

char *cc_real_path(const char *path) {
    wchar_t *w = wide(path, -1, NULL);
    if (!w) return NULL;
    // FILE_FLAG_BACKUP_SEMANTICS is what allows opening a folder.
    HANDLE h = CreateFileW(w, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    char *result = NULL;
    DWORD n = GetFinalPathNameByHandleW(h, NULL, 0, FILE_NAME_NORMALIZED);
    wchar_t *full = n ? calloc((size_t)n + 1, sizeof(wchar_t)) : NULL;
    if (full && GetFinalPathNameByHandleW(h, full, n + 1, FILE_NAME_NORMALIZED)) {
        wchar_t *start = full;
        if (!wcsncmp(full, L"\\\\?\\UNC\\", 8)) { start = full + 6; *start = L'\\'; }
        else if (!wcsncmp(full, L"\\\\?\\", 4)) start = full + 4;
        int size = WideCharToMultiByte(CP_UTF8, 0, start, -1, NULL, 0, NULL, NULL);
        result = size > 0 ? malloc((size_t)size) : NULL;
        if (result) WideCharToMultiByte(CP_UTF8, 0, start, -1, result, size, NULL, NULL);
    }
    free(full);
    CloseHandle(h);
    return result;
}

static int is_link(const WIN32_FIND_DATAW *data) {
    return (data->dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)
        && (data->dwReserved0 == IO_REPARSE_TAG_SYMLINK || data->dwReserved0 == IO_REPARSE_TAG_MOUNT_POINT);
}

int cc_is_link(const char *path) {
    wchar_t *w = wide(path, -1, NULL);
    if (!w) return 0;
    WIN32_FIND_DATAW data;
    HANDLE h = FindFirstFileW(w, &data);
    free(w);
    if (h == INVALID_HANDLE_VALUE) return 0;
    FindClose(h);
    return is_link(&data);
}

// An absolute path with backslashes, plus `tail`. Past MAX_PATH Windows accepts it only with a prefix. The caller frees it.
static wchar_t *long_path(const char *path, const char *tail) {
    int unc = !strncmp(path, "\\\\", 2), prefixed = !strncmp(path, "\\\\?\\", 4);
    const char *prefix = prefixed || strlen(path) + strlen(tail) < MAX_PATH ? "" : unc ? "\\\\?\\UNC\\" : "\\\\?\\";
    if (*prefix && unc) path += 2;
    char *full = malloc(strlen(prefix) + strlen(path) + strlen(tail) + 1);
    if (!full) return NULL;
    strcpy(full, prefix);
    strcat(full, path);
    strcat(full, tail);
    wchar_t *w = wide(full, -1, NULL);
    free(full);
    return w;
}

char *cc_list_folder(const char *path) {
    size_t length = strlen(path), used = 0, capacity = 4096;
    wchar_t *w = long_path(path, length && path[length - 1] == '\\' ? "*" : "\\*");
    if (!w) return NULL;
    WIN32_FIND_DATAW data;
    HANDLE h = FindFirstFileExW(w, FindExInfoBasic, &data, FindExSearchNameMatch, NULL, FIND_FIRST_EX_LARGE_FETCH);
    free(w);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    char *names = malloc(capacity);
    while (names) {
        if (wcscmp(data.cFileName, L".") && wcscmp(data.cFileName, L"..")) {
            // A name is at most 260 units, each at most 3 bytes; one byte before it holds the kind, one more ends the list.
            if (capacity - used < MAX_PATH * 3 + 2) {
                char *larger = realloc(names, capacity *= 2);
                if (!larger) { free(names); names = NULL; break; }
                names = larger;
            }
            names[used++] = (char)(CC_ENTRY | (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? CC_DIRECTORY : 0)
                                   | (data.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN ? CC_HIDDEN : 0) | (is_link(&data) ? CC_LINK : 0));
            used += (size_t)WideCharToMultiByte(CP_UTF8, 0, data.cFileName, -1, names + used, MAX_PATH * 3, NULL, NULL);
        }
        if (!FindNextFileW(h, &data)) break;
    }
    FindClose(h);
    if (names) names[used] = 0;
    return names;
}

int cc_get_file_facts(const char *path, cc_file_facts *facts) {
    wchar_t *w = long_path(path, "");
    if (!w) return -1;
    WIN32_FILE_ATTRIBUTE_DATA data;
    BOOL ok = GetFileAttributesExW(w, GetFileExInfoStandard, &data);
    free(w);
    if (!ok) return -1;
    facts->is_directory = (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    facts->is_hidden = (data.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) != 0;
    facts->size = (int64_t)(((uint64_t)data.nFileSizeHigh << 32) | data.nFileSizeLow);
    // From 1601, in units of 100 nanoseconds. Signed: some files carry a date before 1970.
    int64_t written = (int64_t)(((uint64_t)data.ftLastWriteTime.dwHighDateTime << 32) | data.ftLastWriteTime.dwLowDateTime);
    facts->modified = (double)(written - 116444736000000000LL) / 1e7;
    return 0;
}

// Expands %NAMES%. NULL if missing.
static wchar_t *registry_path(HKEY root, const wchar_t *key) {
    DWORD size = 0;
    if (RegGetValueW(root, key, L"Path", RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, NULL, NULL, &size) != ERROR_SUCCESS) return NULL;
    // The size asked for may not count the expansion.
    size = size * 4 + 65536;
    wchar_t *value = calloc(1, size + sizeof(wchar_t));
    if (value && RegGetValueW(root, key, L"Path", RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, NULL, value, &size) != ERROR_SUCCESS) { free(value); return NULL; }
    return value;
}

char *cc_saved_path(void) {
    wchar_t *machine = registry_path(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment");
    wchar_t *user = registry_path(HKEY_CURRENT_USER, L"Environment");
    size_t n = (machine ? wcslen(machine) : 0) + (user ? wcslen(user) : 0) + 2;
    wchar_t *all = calloc(n, sizeof(wchar_t));
    char *result = NULL;
    if (all) {
        if (machine) wcscpy(all, machine);
        if (machine && user) wcscat(all, L";");
        if (user) wcscat(all, user);
        int size = WideCharToMultiByte(CP_UTF8, 0, all, -1, NULL, 0, NULL, NULL);
        result = size > 0 ? malloc((size_t)size) : NULL;
        if (result) WideCharToMultiByte(CP_UTF8, 0, all, -1, result, size, NULL, NULL);
    }
    free(machine); free(user); free(all);
    return result;
}
#endif
