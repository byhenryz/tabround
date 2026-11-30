#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "moonbit.h"

static char *copy_cstr(moonbit_bytes_t b) {
  int32_t len = Moonbit_array_length(b);
  for (int32_t i = 0; i < len; i++) {
    if (b[i] == 0) {
      return NULL;
    }
  }
  char *s = (char *)malloc((size_t)len + 1);
  if (!s) {
    return NULL;
  }
  if (len > 0) {
    memcpy(s, b, (size_t)len);
  }
  s[len] = '\0';
  return s;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t tabround_read_file(moonbit_bytes_t path, int32_t *ok_out) {
  *ok_out = 0;
  char *cpath = copy_cstr(path);
  if (!cpath) {
    return moonbit_make_bytes_raw(0);
  }
  struct stat st;
  if (stat(cpath, &st) == 0 && S_ISDIR(st.st_mode)) {
    free(cpath);
    return moonbit_make_bytes_raw(0);
  }
  FILE *fp = fopen(cpath, "rb");
  free(cpath);
  if (!fp) {
    return moonbit_make_bytes_raw(0);
  }
  size_t cap = 4096;
  size_t len = 0;
  uint8_t *buf = (uint8_t *)malloc(cap);
  if (!buf) {
    fclose(fp);
    return moonbit_make_bytes_raw(0);
  }
  for (;;) {
    if (len == cap) {
      if (cap > (size_t)INT32_MAX / 2) {
        free(buf);
        fclose(fp);
        return moonbit_make_bytes_raw(0);
      }
      cap *= 2;
      uint8_t *next = (uint8_t *)realloc(buf, cap);
      if (!next) {
        free(buf);
        fclose(fp);
        return moonbit_make_bytes_raw(0);
      }
      buf = next;
    }
    size_t n = fread(buf + len, 1, cap - len, fp);
    len += n;
    if (n == 0) {
      if (ferror(fp)) {
        free(buf);
        fclose(fp);
        return moonbit_make_bytes_raw(0);
      }
      break;
    }
  }
  fclose(fp);
  if (len > (size_t)INT32_MAX) {
    free(buf);
    return moonbit_make_bytes_raw(0);
  }
  moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) {
    memcpy(out, buf, len);
  }
  free(buf);
  *ok_out = 1;
  return out;
}

MOONBIT_FFI_EXPORT
int32_t tabround_write_file(moonbit_bytes_t path, moonbit_bytes_t data) {
  char *cpath = copy_cstr(path);
  if (!cpath) {
    return 0;
  }
  FILE *fp = fopen(cpath, "wb");
  free(cpath);
  if (!fp) {
    return 0;
  }
  int32_t len = Moonbit_array_length(data);
  int32_t ok = 1;
  if (len > 0 && fwrite(data, 1, (size_t)len, fp) != (size_t)len) {
    ok = 0;
  }
  if (fclose(fp) != 0) {
    ok = 0;
  }
  return ok;
}

MOONBIT_FFI_EXPORT
int32_t tabround_write_stdout(moonbit_bytes_t data) {
#ifdef SIGPIPE
  signal(SIGPIPE, SIG_IGN);
#endif
  int32_t len = Moonbit_array_length(data);
  if (len > 0 && fwrite(data, 1, (size_t)len, stdout) != (size_t)len) {
    return 0;
  }
  return fflush(stdout) == 0 ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t tabround_write_stderr(moonbit_bytes_t data) {
#ifdef SIGPIPE
  signal(SIGPIPE, SIG_IGN);
#endif
  int32_t len = Moonbit_array_length(data);
  if (len > 0 && fwrite(data, 1, (size_t)len, stderr) != (size_t)len) {
    return 0;
  }
  return fflush(stderr) == 0 ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t tabround_same_file(moonbit_bytes_t path_a, moonbit_bytes_t path_b) {
  char *ca = copy_cstr(path_a);
  char *cb = copy_cstr(path_b);
  if (!ca || !cb) {
    free(ca);
    free(cb);
    return 0;
  }
  int32_t same = 0;
  if (strcmp(ca, cb) == 0) {
    same = 1;
  } else {
    struct stat sa, sb;
    if (stat(ca, &sa) == 0 && stat(cb, &sb) == 0 &&
        sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino) {
      same = 1;
    } else {
      char ra[PATH_MAX];
      char rb[PATH_MAX];
      if (realpath(ca, ra) != NULL && realpath(cb, rb) != NULL &&
          strcmp(ra, rb) == 0) {
        same = 1;
      }
    }
  }
  free(ca);
  free(cb);
  return same;
}

MOONBIT_FFI_EXPORT
void tabround_exit(int32_t code) {
  exit(code);
}
