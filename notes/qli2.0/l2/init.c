/*
 * Minimal init for L2: Dovetail 6.18 + Xenomai 3.3.3 on arm64 QEMU.
 *
 * Checks:
 *  - IRQ pipeline / Cobalt boot markers (from /dev/kmsg)
 *  - /proc/xenomai/version
 *  - arch_timer interrupt count in /proc/interrupts
 *  - proxy tick registration (synthetic IRQ, reported via kmsg)
 *  - online CPUs
 *  - timer wakeups (clock_nanosleep loop)
 *
 * Prints "L2 PASS" or "L2 FAIL: ..." then powers off.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/utsname.h>

static int failures;

static void result(int ok, const char *what, const char *detail)
{
	printf("%s %-22s %s\n", ok ? "[ OK ]" : "[FAIL]", what, detail ? detail : "");
	if (!ok)
		failures++;
}

static void mount_all(void)
{
	mkdir("/proc", 0555);
	mkdir("/sys", 0555);
	mkdir("/dev", 0755);
	mkdir("/tmp", 01777);

	if (mount("devtmpfs", "/dev", "devtmpfs", 0, NULL) < 0 && errno != EBUSY)
		printf("[WARN] mount devtmpfs: %s\n", strerror(errno));
	if (mount("proc", "/proc", "proc", 0, NULL) < 0 && errno != EBUSY)
		printf("[WARN] mount proc: %s\n", strerror(errno));
	if (mount("sysfs", "/sys", "sysfs", 0, NULL) < 0 && errno != EBUSY)
		printf("[WARN] mount sysfs: %s\n", strerror(errno));
}

static long read_file(const char *path, char *buf, size_t bufsz)
{
	int fd = open(path, O_RDONLY);
	long n;

	if (fd < 0)
		return -1;
	n = read(fd, buf, bufsz - 1);
	close(fd);
	if (n < 0)
		return -1;
	buf[n] = '\0';
	return n;
}

static char *trim(char *s)
{
	char *e;

	while (*s == ' ' || *s == '\t' || *s == '\n')
		s++;
	e = s + strlen(s);
	while (e > s && (e[-1] == '\n' || e[-1] == '\r' || e[-1] == ' '))
		*--e = '\0';
	return s;
}

/* Sum the per-CPU counters in the first /proc/interrupts line matching @name.
 * @found is set to 1 when a matching line was parsed. */
static unsigned long long irq_sum_for(char *irqfile, const char *name, int *found)
{
	char *p = irqfile;
	char *line;

	*found = 0;
	while ((line = strsep(&p, "\n")) != NULL) {
		char *colon, *tok, *save;
		unsigned long long total = 0;

		if (!strstr(line, name))
			continue;
		colon = strchr(line, ':');
		if (!colon)
			continue;
		tok = strtok_r(colon + 1, " \t", &save);
		while (tok && tok[0] >= '0' && tok[0] <= '9') {
			total += strtoull(tok, NULL, 10);
			tok = strtok_r(NULL, " \t", &save);
		}
		*found = 1;
		return total;
	}
	return 0;
}

/* Count occurrences of @needle in the kernel log. Returns -1 if /dev/kmsg
 * cannot be read. */
static int kmsg_count(const char *needle)
{
	int fd = open("/dev/kmsg", O_RDONLY | O_NONBLOCK);
	char buf[65536];
	ssize_t n;
	int count = 0;

	if (fd < 0)
		return -1;
	while ((n = read(fd, buf, sizeof(buf) - 1)) > 0) {
		char *p = buf;

		buf[n] = '\0';
		while ((p = strstr(p, needle)) != NULL) {
			count++;
			p += strlen(needle);
		}
	}
	close(fd);
	return count;
}

int main(void)
{
	char buf[131072], cpus[64];
	struct utsname u;
	unsigned long long timer_irqs;
	char detail[128];
	int found, i, console, proxy_count;

	mount_all();

	console = open("/dev/console", O_WRONLY);
	if (console >= 0) {
		dup2(console, STDOUT_FILENO);
		dup2(console, STDERR_FILENO);
	}

	printf("\n=== L2: Dovetail 6.18 + Xenomai 3.3.3 on arm64 QEMU ===\n");

	if (uname(&u) == 0)
		result(1, "uname", u.release);
	else
		result(0, "uname", "uname() failed");

	if (read_file("/proc/xenomai/version", buf, sizeof(buf)) > 0)
		result(strncmp(trim(buf), "3.3", 3) == 0, "xenomai version", trim(buf));
	else
		result(0, "xenomai version", "/proc/xenomai/version missing");

	if (read_file("/sys/devices/system/cpu/online", buf, sizeof(buf)) > 0) {
		snprintf(cpus, sizeof(cpus), "%s", trim(buf));
		result(strcmp(cpus, "0") != 0, "online cpus", cpus);
	} else {
		result(0, "online cpus", "cannot read");
	}

	if (read_file("/proc/interrupts", buf, sizeof(buf)) > 0) {
		timer_irqs = irq_sum_for(buf, "arch_timer", &found);
		snprintf(detail, sizeof(detail), "total = %llu", timer_irqs);
		result(found && timer_irqs > 0, "arch_timer IRQs",
		       found ? detail : "not found");
	} else {
		result(0, "/proc/interrupts", "cannot read");
	}

	/* The proxy tick is a synthetic per-CPU IRQ, not listed in
	 * /proc/interrupts; its registration is announced per CPU. */
	proxy_count = kmsg_count("proxy tick device registered");
	if (proxy_count >= 0) {
		snprintf(detail, sizeof(detail), "%d CPU(s) registered", proxy_count);
		result(proxy_count >= 2, "proxy tick", detail);
	} else {
		result(0, "proxy tick", "/dev/kmsg unreadable");
	}

	i = kmsg_count("IRQ pipeline enabled");
	result(i >= 1, "pipeline enabled", i >= 1 ? "announced" : "missing");
	i = kmsg_count("IRQ pipeline: high-priority Xenomai stage added.");
	result(i >= 1, "pipeline stage", i >= 1 ? "announced" : "missing");
	i = kmsg_count("Cobalt v");
	result(i >= 1, "Cobalt banner", i >= 1 ? "present" : "missing");

	{
		struct timespec start, now, req = { .tv_sec = 1, .tv_nsec = 0 };
		double elapsed = 0;

		clock_gettime(CLOCK_MONOTONIC, &start);
		for (i = 0; i < 5; i++) {
			if (clock_nanosleep(CLOCK_MONOTONIC, 0, &req, NULL) != 0) {
				result(0, "timer wakeups", "clock_nanosleep failed");
				break;
			}
		}
		clock_gettime(CLOCK_MONOTONIC, &now);
		elapsed = (now.tv_sec - start.tv_sec) +
			  (now.tv_nsec - start.tv_nsec) / 1e9;
		if (i == 5) {
			snprintf(detail, sizeof(detail),
				 "5 x 1s sleep took %.2fs", elapsed);
			result(elapsed >= 4.5 && elapsed <= 7.0, "timer wakeups", detail);
		}
	}

	if (failures == 0)
		printf("\nL2 PASS\n");
	else
		printf("\nL2 FAIL: %d check(s) failed\n", failures);

	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	for (;;)
		pause();
	return 0;
}
