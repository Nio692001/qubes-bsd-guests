/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host libXpm mock for qubes-img-rgba fuzzing. */
#ifndef FUZZ_MOCK_X11_XPM_H
#define FUZZ_MOCK_X11_XPM_H

#define XpmSuccess 0

typedef struct {
	char *string;
	char *symbolic;
	char *m_color;
	char *g4_color;
	char *g_color;
	char *c_color;
} XpmColor;

typedef struct {
	unsigned int width;
	unsigned int height;
	unsigned int cpp;
	unsigned int ncolors;
	XpmColor *colorTable;
	unsigned int *data;
} XpmImage;

int XpmReadFileToXpmImage(char *filename, XpmImage *image, void *info);
void XpmFreeXpmImage(XpmImage *image);

#endif /* FUZZ_MOCK_X11_XPM_H */
