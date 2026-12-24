/* SPDX-License-Identifier: ISC */
/* ktest.h: a few lines of test frame shared by the host tests. */
#ifndef KTEST_H
#define KTEST_H
static int ktest_failed, ktest_checks;
static const char *ktest_name = "";
#define CHECK(cond, ...) do {							\
	ktest_checks++;								\
	if (!(cond)) {								\
		ktest_failed++;							\
		printf("  FAIL %s: %s:%d: ", ktest_name, __FILE__, __LINE__);	\
		printf(__VA_ARGS__);						\
		printf("\n");							\
	}									\
} while (0)
#define RUN(fn) do {								\
	int before_ = ktest_failed;						\
	ktest_name = #fn;							\
	fn();									\
	printf("%s %s\n", ktest_failed == before_ ? "ok  " : "FAIL", #fn);	\
} while (0)
#define KTEST_END() do {							\
	printf("%d checks, %d failed\n", ktest_checks, ktest_failed);		\
	return (ktest_failed != 0);						\
} while (0)
#endif
