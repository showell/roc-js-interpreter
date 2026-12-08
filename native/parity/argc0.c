/* native/parity/argc0.c: runs the program named by its one argument with
 * an empty argv (argc 0), which a shell can't do, for quality_assurance/check_native_platform_parity.shale's
 * `argc 0` case. */
#include <stdio.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: argc0 <program>\n");
        return 2;
    }
    char *none[] = {NULL};
    execve(argv[1], none, environ);
    perror("argc0: execve");
    return 127;
}
