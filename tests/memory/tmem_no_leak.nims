# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Aryan Ameri

## The build of ``tmem_no_leak`` alone. The test is skip-listed, so it is
## checked on its own by ``nim check``, which reads no testament matrix:
## without the define here the counting allocator refuses to compile.
## Testament's matrix sets it as well.

switch("define", "useMalloc")
