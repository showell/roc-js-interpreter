// x86/stepcount.c: an exact dynamic instruction count of any executable,
// by address, for x86/cost.shale's `stepped=` (x86/COST.md, "Counting
// another compiler's executable"). The box has no valgrind, no qemu and no
// PMU (x86/COST.md, "What the box has"), and js-x86's counter only counts
// js-x86's own executables, so this runs a program under ptrace one
// instruction at a time and counts each address it stops at.
//
//   stepcount <out> <program> [args...]
//
// Each stop is an instruction about to run, and every one runs: the first
// is the entry, after the exec; the last is the exit's syscall, after which
// no stop comes. So the counts are exact, the kernel's own work aside.
// Address randomization is off in the child, so two runs count the same
// addresses. <out> gets the program's mappings (/proc/<pid>/maps at the
// entry), then `count <address> <times>` a line, the address in hex. The
// program's output is its own; stepcount exits with its exit code.
//
// It runs about a million instructions a second of the box's time: two
// system calls and a register read for each.
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/personality.h>
#include <sys/ptrace.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>

#define TABLE_BITS 22
#define TABLE_SIZE (1u << TABLE_BITS)

typedef struct {
  uint64_t address;
  uint64_t times;
} Slot;

static Slot table[TABLE_SIZE];
static uint64_t used;

static void counted(uint64_t address) {
  uint64_t i = (address * 0x9E3779B97F4A7C15ull) >> (64 - TABLE_BITS);
  for (;;) {
    Slot *s = &table[i];
    if (s->times != 0 && s->address == address) {
      s->times++;
      return;
    }
    if (s->times == 0) {
      if (++used > TABLE_SIZE / 2) {
        fprintf(stderr, "stepcount: more than %u addresses\n", TABLE_SIZE / 2);
        exit(2);
      }
      s->address = address;
      s->times = 1;
      return;
    }
    i = (i + 1) & (TABLE_SIZE - 1);
  }
}

static uint64_t rip_of(pid_t pid) {
  errno = 0;
  long rip = ptrace(PTRACE_PEEKUSER, pid, offsetof(struct user_regs_struct, rip), 0);
  if (errno != 0) {
    perror("stepcount: PTRACE_PEEKUSER");
    exit(2);
  }
  return (uint64_t)rip;
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: stepcount <out> <program> [args...]\n");
    return 2;
  }
  FILE *out = fopen(argv[1], "w");
  if (out == NULL) {
    perror("stepcount: the output file");
    return 2;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("stepcount: fork");
    return 2;
  }
  if (pid == 0) {
    if (ptrace(PTRACE_TRACEME, 0, 0, 0) != 0) {
      perror("stepcount: PTRACE_TRACEME");
      _exit(127);
    }
    personality(ADDR_NO_RANDOMIZE);
    execv(argv[2], argv + 2);
    perror("stepcount: exec");
    _exit(127);
  }
  int status;
  if (waitpid(pid, &status, 0) != pid || !WIFSTOPPED(status)) {
    fprintf(stderr, "stepcount: the program did not stop at its exec\n");
    return 2;
  }
  ptrace(PTRACE_SETOPTIONS, pid, 0, PTRACE_O_EXITKILL);
  char maps_path[64];
  snprintf(maps_path, sizeof maps_path, "/proc/%d/maps", (int)pid);
  FILE *maps = fopen(maps_path, "r");
  if (maps != NULL) {
    char line[4096];
    while (fgets(line, sizeof line, maps) != NULL) fprintf(out, "map %s", line);
    fclose(maps);
  }
  uint64_t steps = 0;
  int signal_to_pass = 0;
  counted(rip_of(pid));
  steps++;
  for (;;) {
    if (ptrace(PTRACE_SINGLESTEP, pid, 0, signal_to_pass) != 0) {
      perror("stepcount: PTRACE_SINGLESTEP");
      return 2;
    }
    if (waitpid(pid, &status, 0) != pid) {
      perror("stepcount: waitpid");
      return 2;
    }
    if (WIFEXITED(status) || WIFSIGNALED(status)) break;
    int sig = WSTOPSIG(status);
    signal_to_pass = sig == SIGTRAP ? 0 : sig;
    if (signal_to_pass != 0) continue;
    counted(rip_of(pid));
    steps++;
  }
  for (uint32_t i = 0; i < TABLE_SIZE; i++) {
    if (table[i].times != 0) fprintf(out, "count %llx %llu\n", (unsigned long long)table[i].address, (unsigned long long)table[i].times);
  }
  fprintf(out, "steps %llu\n", (unsigned long long)steps);
  fclose(out);
  if (WIFSIGNALED(status)) {
    fprintf(stderr, "stepcount: the program ended by signal %d\n", WTERMSIG(status));
    return 128 + WTERMSIG(status);
  }
  return WEXITSTATUS(status);
}
