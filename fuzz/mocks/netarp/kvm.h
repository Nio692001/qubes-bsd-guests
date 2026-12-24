/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock kvm.h for portable meminfo-writer.c fuzzing. */
#ifndef FUZZ_MOCK_KVM_H
#define FUZZ_MOCK_KVM_H

typedef struct fuzz_kvm kvm_t;

struct kvm_swap {
	char ksw_devname[32];
	int  ksw_used;
	int  ksw_total;
	int  ksw_flags;
};

kvm_t *fuzz_kvm_openfiles(const char *execfile, const char *corefile,
    const char *swapfile, int flags, char *errbuf);
int fuzz_kvm_getswapinfo(kvm_t *kd, struct kvm_swap *swap_ary, int swap_max,
    int flags);

#define kvm_openfiles   fuzz_kvm_openfiles
#define kvm_getswapinfo fuzz_kvm_getswapinfo

#endif /* FUZZ_MOCK_KVM_H */
