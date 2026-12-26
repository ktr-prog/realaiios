#ifndef ADDRESS_RESERVE_H
#define ADDRESS_RESERVE_H
#include <stddef.h>
/// Reserves enough address space for the file (no-op if already reserved). Returns 1 on success.
int kai_reserve_for_file(const char *path);
/// Size of the current reservation in bytes (0 = none).
size_t kai_reserved_size(void);
#endif
