/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#pragma once

#define NVRM_VRAM_ABI_VERSION 2u
#define NVRM_VRAM_FN_ALLOC    "nvAllocVram"
#define NVRM_VRAM_FN_FREE     "nvFreeVram"

#define NVRM_VRAM_FN_SCANOUT  "nvScanoutInfo"

#define NVRM_VRAM_BAR1_BUDGET (192ull * 1024ull * 1024ull)

/* NVRMVramRequest::flags (ABI v2, backward compatible: old callers pass 0) */
#define NVRM_VRAM_FLAG_ALLOW_IOMD (1u << 0) /* caller accepts a prepared (possibly non-contiguous) IOMemoryDescriptor* in handle */
#define NVRM_VRAM_FLAG_IS_IOMD    (1u << 1) /* callee returned a prepared IOMemoryDescriptor* in handle */

struct NVRMVramRequest {
    unsigned int       version;
    unsigned int       flags;
    unsigned long long size;
    unsigned long long actualSize;
    unsigned long long phys;
    void              *kva;
    void              *handle;
    unsigned long long mappedTotal;
    unsigned int width, height, pitch;
    unsigned long long allocationCookie;
};
