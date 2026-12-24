/* SPDX-License-Identifier: BSD-3-Clause */
#ifndef FUZZ_MOCK_DEBUG_H
#define FUZZ_MOCK_DEBUG_H

#define DPRINTF(...)  do { } while (0)
#define DPERROR(msg)  do { (void)(msg); } while (0)

#endif /* FUZZ_MOCK_DEBUG_H */
