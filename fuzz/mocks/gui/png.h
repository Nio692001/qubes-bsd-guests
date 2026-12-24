/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host libpng mock for qubes-img-rgba fuzzing. */
#ifndef FUZZ_MOCK_PNG_H
#define FUZZ_MOCK_PNG_H

#include <setjmp.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#define PNG_LIBPNG_VER_STRING "1.6.0-mock"
#define PNG_FILLER_AFTER 1

typedef uint8_t png_byte;
typedef png_byte *png_bytep;
typedef struct fuzz_png_struct *png_structp;
typedef struct fuzz_png_info *png_infop;

int png_sig_cmp(const uint8_t *sig, size_t start, size_t num_to_check);
png_structp png_create_read_struct(const char *ver, void *ep, void *efn, void *wfn);
png_infop png_create_info_struct(png_structp p);
void png_destroy_read_struct(png_structp *pp, png_infop *ip, void *ep);
jmp_buf *fuzz_png_jmpbuf_ptr(png_structp p);
#define png_jmpbuf(p) (*fuzz_png_jmpbuf_ptr(p))
void png_init_io(png_structp p, FILE *f);
void png_read_info(png_structp p, png_infop i);
void png_set_expand(png_structp p);
void png_set_strip_16(png_structp p);
void png_set_gray_to_rgb(png_structp p);
void png_set_add_alpha(png_structp p, uint32_t filler, int flags);
int png_set_interlace_handling(png_structp p);
void png_read_update_info(png_structp p, png_infop i);
unsigned png_get_image_width(png_structp p, png_infop i);
unsigned png_get_image_height(png_structp p, png_infop i);
size_t png_get_rowbytes(png_structp p, png_infop i);
void png_read_image(png_structp p, png_bytep *rows);
void png_read_end(png_structp p, png_infop i);

#endif /* FUZZ_MOCK_PNG_H */
