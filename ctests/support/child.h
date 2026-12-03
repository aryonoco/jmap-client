/* SPDX-License-Identifier: BSD-2-Clause */
/* Copyright (c) 2026 Aryan Ameri */
/*
 * Fork harness. The runtime's lifecycle and allocator state is per
 * process and can never be reset, so every case that touches it runs in
 * a child of its own. The child's stderr is a pipe, so a case can assert
 * that nothing was written to it, and a second pipe carries whatever the
 * case wants to report back from a path that never returns.
 */
#ifndef JMC_CHILD_H
#define JMC_CHILD_H
#include <errno.h>
#include <poll.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

typedef struct {
  int exit_code;       /* -1 when the child died from a signal */
  int term_signal;     /* 0 when the child exited */
  size_t stderr_bytes; /* everything the child wrote to fd 2 */
  char marker[64];     /* what the child wrote to marker_fd, NUL-terminated */
} child_result;

static inline void child_die(const char *what) {
  perror(what);
  exit(2);
}

/* Reads whatever is ready on fd. Returns 0 once the writer has closed
 * it. Captured stderr is echoed to the parent's stderr, so a sanitizer
 * report from the child is seen, not just counted. */
static inline int child_drain(int fd, char *marker, size_t *marker_len,
                              size_t *stderr_bytes) {
  char buf[4096];
  const ssize_t n = read(fd, buf, sizeof buf);
  if (n < 0) {
    if (errno == EINTR) {
      return 1;
    }
    child_die("read");
  }
  if (n == 0) {
    return 0;
  }
  if (stderr_bytes != NULL) {
    *stderr_bytes += (size_t)n;
    if (write(STDERR_FILENO, buf, (size_t)n) < 0) {
      child_die("write");
    }
  } else {
    const size_t room = 63 - *marker_len;
    const size_t take = (size_t)n < room ? (size_t)n : room;
    memcpy(marker + *marker_len, buf, take);
    *marker_len += take;
  }
  return 1;
}

static inline child_result child_run(void (*body)(int marker_fd)) {
  int err[2];
  int mark[2];
  if (pipe(err) != 0 || pipe(mark) != 0) {
    child_die("pipe");
  }
  fflush(NULL); /* or the child's copy of a pending buffer prints twice */
  const pid_t pid = fork();
  if (pid < 0) {
    child_die("fork");
  }
  if (pid == 0) {
    close(err[0]);
    close(mark[0]);
    if (dup2(err[1], STDERR_FILENO) < 0) {
      _exit(3);
    }
    close(err[1]);
    body(mark[1]);
    _exit(0);
  }
  close(err[1]);
  close(mark[1]);

  child_result r;
  memset(&r, 0, sizeof r);
  size_t marker_len = 0;
  /* Both pipes are drained together: a child blocked on a full stderr
   * pipe would never close the marker pipe, and waitpid would hang. */
  struct pollfd fds[2] = {{.fd = err[0], .events = POLLIN},
                          {.fd = mark[0], .events = POLLIN}};
  int open_fds = 2;
  while (open_fds > 0) {
    if (poll(fds, 2, -1) < 0) {
      if (errno == EINTR) {
        continue;
      }
      child_die("poll");
    }
    for (int i = 0; i < 2; i++) {
      if (fds[i].fd >= 0 &&
          (fds[i].revents & (POLLIN | POLLHUP | POLLERR)) != 0 &&
          !child_drain(fds[i].fd, r.marker, &marker_len,
                       i == 0 ? &r.stderr_bytes : NULL)) {
        close(fds[i].fd);
        fds[i].fd = -1;
        open_fds--;
      }
    }
  }
  r.marker[marker_len] = '\0';

  int status = 0;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      child_die("waitpid");
    }
  }
  if (WIFSIGNALED(status)) {
    r.exit_code = -1;
    r.term_signal = WTERMSIG(status);
  } else {
    r.exit_code = WEXITSTATUS(status);
    r.term_signal = 0;
  }
  return r;
}

#endif
