// SPDX-License-Identifier: AGPL-3.0-or-later
/*
 * ve-h264-test: check the H616 video engine (/dev/sun50i-ve) end to end.
 *
 * Takes MJPEG frames from a V4L2 capture device (the MS2131) or one JPEG file,
 * decodes each on the engine into a kernel-owned surface, encodes it to H.264
 * at a fixed QP and writes an Annex B stream. The SPS, PPS and slice headers
 * are written here, from ITU-T H.264 (7.3.2.1, 7.3.2.2, 7.3.3), as the driver
 * expects (include/uapi/linux/sun50i-ve.h).
 *
 *   ve-h264-test [-d /dev/video0 | -j frame.jpg] [-n frames] [-q qp]
 *                [-g gop] [-c] [-s WxH] [-o out.h264] [-r surface.nv12]
 *
 * -r writes the first decoded surface (NV12, padded rows cut off) to a file,
 * to compare the engine's JPEG decoding with a software decoder.
 *
 * Play the result on a computer: ffplay out.h264, or
 * ffprobe -show_frames out.h264 to check every frame decodes.
 */
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <linux/videodev2.h>
#include <linux/sun50i-ve.h>

#define die(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); exit(1); } while (0)

/* --- bit writer (MSB first, RBSP without emulation prevention) ------------ */

struct bits {
	uint8_t buf[SUN50I_VE_MAX_UNIT_BYTES];
	unsigned int n; /* bits written */
};

static void put_bit(struct bits *b, unsigned int v)
{
	if (b->n >= 8 * sizeof(b->buf))
		die("header unit too long");
	if (v)
		b->buf[b->n / 8] |= 0x80 >> (b->n % 8);
	b->n++;
}

static void put_u(struct bits *b, unsigned int nbits, uint32_t v)
{
	while (nbits--)
		put_bit(b, (v >> nbits) & 1);
}

/* ue(v), 9.1: leadingZeroBits zeros, then codeNum + 1 in binary. */
static void put_ue(struct bits *b, uint32_t v)
{
	uint64_t x = (uint64_t)v + 1;
	int len = 0;

	while ((x >> len) > 1)
		len++;
	put_u(b, len, 0);
	put_u(b, len + 1, (uint32_t)x);
}

/* se(v), 9.1.1: k > 0 -> 2k - 1, k <= 0 -> -2k. */
static void put_se(struct bits *b, int32_t v)
{
	put_ue(b, v > 0 ? 2 * (uint32_t)v - 1 : 2 * (uint32_t)(-v));
}

/* rbsp_trailing_bits(), 7.3.2.11. */
static void put_trailing(struct bits *b)
{
	put_bit(b, 1);
	while (b->n % 8)
		put_bit(b, 0);
}

/* --- headers -------------------------------------------------------------- */

#define LOG2_MAX_FRAME_NUM 8

struct enc_params {
	unsigned int width, height; /* visible size */
	int cabac;
	unsigned int qp;
};

static void write_sps(struct bits *b, const struct enc_params *p)
{
	unsigned int mbw = (p->width + 15) / 16, mbh = (p->height + 15) / 16;
	unsigned int crop_r = (mbw * 16 - p->width) / 2; /* CropUnitX = 2 (4:2:0) */
	unsigned int crop_b = (mbh * 16 - p->height) / 2; /* CropUnitY = 2 (frame) */

	put_u(b, 8, 0x67);                 /* nal_ref_idc 3, nal_unit_type 7 */
	if (p->cabac) {
		put_u(b, 8, 77);           /* profile_idc: Main */
		put_u(b, 8, 0x40);         /* constraint_set1 (Main-compatible) */
	} else {
		put_u(b, 8, 66);           /* profile_idc: Baseline */
		put_u(b, 8, 0xc0);         /* constraint_set0+1: Constrained Baseline */
	}
	put_u(b, 8, 40);                   /* level_idc 4.0: 1080p30 */
	put_ue(b, 0);                      /* seq_parameter_set_id */
	put_ue(b, LOG2_MAX_FRAME_NUM - 4); /* log2_max_frame_num_minus4 */
	put_ue(b, 2);                      /* pic_order_cnt_type: from frame_num */
	put_ue(b, 1);                      /* max_num_ref_frames */
	put_bit(b, 0);                     /* gaps_in_frame_num_value_allowed_flag */
	put_ue(b, mbw - 1);                /* pic_width_in_mbs_minus1 */
	put_ue(b, mbh - 1);                /* pic_height_in_map_units_minus1 */
	put_bit(b, 1);                     /* frame_mbs_only_flag */
	put_bit(b, 1);                     /* direct_8x8_inference_flag */
	if (crop_r || crop_b) {
		put_bit(b, 1);             /* frame_cropping_flag */
		put_ue(b, 0);
		put_ue(b, crop_r);
		put_ue(b, 0);
		put_ue(b, crop_b);
	} else {
		put_bit(b, 0);
	}
	put_bit(b, 1);                     /* vui_parameters_present_flag */
	/* vui_parameters(), E.1.1 */
	put_bit(b, 0);                     /* aspect_ratio_info_present_flag */
	put_bit(b, 0);                     /* overscan_info_present_flag */
	/*
	 * The surface holds the JPEG's samples unchanged: JFIF, i.e. full range
	 * with BT.601 coefficients, of an sRGB picture. Without this a player
	 * takes limited range and stretches the levels.
	 */
	put_bit(b, 1);                     /* video_signal_type_present_flag */
	put_u(b, 3, 5);                    /* video_format: unspecified */
	put_bit(b, 1);                     /* video_full_range_flag */
	put_bit(b, 1);                     /* colour_description_present_flag */
	put_u(b, 8, 1);                    /* colour_primaries: BT.709 (sRGB) */
	put_u(b, 8, 13);                   /* transfer_characteristics: sRGB */
	put_u(b, 8, 6);                    /* matrix_coefficients: BT.601 */
	put_bit(b, 0);                     /* chroma_loc_info_present_flag */
	put_bit(b, 0);                     /* timing_info_present_flag (rate varies) */
	put_bit(b, 0);                     /* nal_hrd_parameters_present_flag */
	put_bit(b, 0);                     /* vcl_hrd_parameters_present_flag */
	put_bit(b, 0);                     /* pic_struct_present_flag */
	/* No reordering: a decoder may show each frame as soon as it has it. */
	put_bit(b, 1);                     /* bitstream_restriction_flag */
	put_bit(b, 1);                     /* motion_vectors_over_pic_boundaries_flag */
	put_ue(b, 2);                      /* max_bytes_per_pic_denom (default) */
	put_ue(b, 1);                      /* max_bits_per_mb_denom (default) */
	put_ue(b, 15);                     /* log2_max_mv_length_horizontal */
	put_ue(b, 15);                     /* log2_max_mv_length_vertical */
	put_ue(b, 0);                      /* max_num_reorder_frames */
	put_ue(b, 1);                      /* max_dec_frame_buffering */
	put_trailing(b);
}

static void write_pps(struct bits *b, const struct enc_params *p)
{
	put_u(b, 8, 0x68);                 /* nal_ref_idc 3, nal_unit_type 8 */
	put_ue(b, 0);                      /* pic_parameter_set_id */
	put_ue(b, 0);                      /* seq_parameter_set_id */
	put_bit(b, p->cabac);              /* entropy_coding_mode_flag */
	put_bit(b, 0);                     /* bottom_field_pic_order_in_frame_present_flag */
	put_ue(b, 0);                      /* num_slice_groups_minus1 */
	put_ue(b, 0);                      /* num_ref_idx_l0_default_active_minus1 */
	put_ue(b, 0);                      /* num_ref_idx_l1_default_active_minus1 */
	put_bit(b, 0);                     /* weighted_pred_flag */
	put_u(b, 2, 0);                    /* weighted_bipred_idc */
	put_se(b, 0);                      /* pic_init_qp_minus26 */
	put_se(b, 0);                      /* pic_init_qs_minus26 */
	put_se(b, 0);                      /* chroma_qp_index_offset */
	put_bit(b, 1);                     /* deblocking_filter_control_present_flag */
	put_bit(b, 0);                     /* constrained_intra_pred_flag */
	put_bit(b, 0);                     /* redundant_pic_cnt_present_flag */
	put_trailing(b);
}

/* Slice header up to its last element; the engine writes the slice data. */
static void write_slice(struct bits *b, const struct enc_params *p, int idr,
			unsigned int frame_num, unsigned int idr_pic_id,
			const struct sun50i_ve_encode *e)
{
	put_u(b, 8, idr ? 0x65 : 0x61);    /* nal_ref_idc 3, type 5 (IDR) or 1 */
	put_ue(b, 0);                      /* first_mb_in_slice */
	put_ue(b, idr ? 7 : 5);            /* slice_type: I or P, all slices alike */
	put_ue(b, 0);                      /* pic_parameter_set_id */
	put_u(b, LOG2_MAX_FRAME_NUM, frame_num);
	if (idr)
		put_ue(b, idr_pic_id);
	if (!idr) {
		put_bit(b, 0);             /* num_ref_idx_active_override_flag */
		put_bit(b, 0);             /* ref_pic_list_modification_flag_l0 */
	}
	/* dec_ref_pic_marking() */
	if (idr) {
		put_bit(b, 0);             /* no_output_of_prior_pics_flag */
		put_bit(b, 0);             /* long_term_reference_flag */
	} else {
		put_bit(b, 0);             /* adaptive_ref_pic_marking_mode_flag */
	}
	if (p->cabac && !idr)
		put_ue(b, e->cabac_init_idc);
	put_se(b, (int)p->qp - 26);        /* slice_qp_delta */
	put_ue(b, e->deblocking_filter_idc);
	if (e->deblocking_filter_idc != 1) {
		put_se(b, e->alpha_offset_div2);
		put_se(b, e->beta_offset_div2);
	}
}

/* --- capture ---------------------------------------------------------------- */

struct cap {
	int fd;
	void *mem[4];
	size_t len[4];
	unsigned int count;
};

static void xioctl(int fd, unsigned long req, void *arg, const char *what)
{
	int r;

	do
		r = ioctl(fd, req, arg);
	while (r < 0 && errno == EINTR);
	if (r < 0)
		die("%s: %s", what, strerror(errno));
}

static void cap_open(struct cap *c, const char *dev, unsigned int *w, unsigned int *h)
{
	struct v4l2_format fmt = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
	struct v4l2_requestbuffers rb = { .count = 4, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
					  .memory = V4L2_MEMORY_MMAP };
	enum v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;

	c->fd = open(dev, O_RDWR);
	if (c->fd < 0)
		die("%s: %s", dev, strerror(errno));
	fmt.fmt.pix.width = *w;
	fmt.fmt.pix.height = *h;
	fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_MJPEG;
	fmt.fmt.pix.field = V4L2_FIELD_ANY;
	xioctl(c->fd, VIDIOC_S_FMT, &fmt, "VIDIOC_S_FMT");
	if (fmt.fmt.pix.pixelformat != V4L2_PIX_FMT_MJPEG)
		die("%s does not give MJPEG", dev);
	*w = fmt.fmt.pix.width;
	*h = fmt.fmt.pix.height;
	xioctl(c->fd, VIDIOC_REQBUFS, &rb, "VIDIOC_REQBUFS");
	if (rb.count < 2 || rb.count > 4)
		die("got %u capture buffers", rb.count);
	c->count = rb.count;
	for (unsigned int i = 0; i < c->count; i++) {
		struct v4l2_buffer buf = { .type = rb.type, .memory = rb.memory, .index = i };

		xioctl(c->fd, VIDIOC_QUERYBUF, &buf, "VIDIOC_QUERYBUF");
		c->len[i] = buf.length;
		c->mem[i] = mmap(NULL, buf.length, PROT_READ, MAP_SHARED, c->fd, buf.m.offset);
		if (c->mem[i] == MAP_FAILED)
			die("mmap: %s", strerror(errno));
		xioctl(c->fd, VIDIOC_QBUF, &buf, "VIDIOC_QBUF");
	}
	xioctl(c->fd, VIDIOC_STREAMON, &type, "VIDIOC_STREAMON");
}

static const char *st_name(unsigned int st)
{
	static const char *const n[] = { "OK", "INVALID", "FAULT", "NOT_CONFIGURED",
		"JPEG_BAD", "JPEG_UNSUPPORTED", "JPEG_SIZE", "NO_REFERENCE",
		"STREAM_FULL", "NO_PASS", "ENGINE_ERROR", "TIMEOUT", "UNAVAILABLE" };

	return st < sizeof(n) / sizeof(n[0]) ? n[st] : "?";
}

/* Write surface 0 as plain NV12 of the visible size. */
static void dump_surface(int ve, const struct sun50i_ve_config *cfg,
			 unsigned int w, unsigned int h, const char *path)
{
	struct sun50i_ve_surface_io io = { 0 };
	uint8_t *img = malloc(cfg->surface_bytes);
	FILE *f = fopen(path, "wb");

	if (!img || !f)
		die("cannot write %s", path);
	io.data = (uintptr_t)img;
	io.bytes = cfg->surface_bytes;
	io.surface = 0;
	if (ioctl(ve, SUN50I_VE_IOC_SURFACE_READ, &io) < 0)
		die("SURFACE_READ: %s (%s)", strerror(errno), st_name(io.status));
	for (unsigned int y = 0; y < h; y++)
		fwrite(img + y * cfg->luma_stride, 1, w, f);
	for (unsigned int y = 0; y < h / 2; y++)
		fwrite(img + cfg->chroma_offset + y * cfg->chroma_stride, 1, w, f);
	fclose(f);
	free(img);
	printf("surface: luma stride %u, rows %u, chroma at %u stride %u -> %s\n",
	       cfg->luma_stride, cfg->luma_rows, cfg->chroma_offset, cfg->chroma_stride, path);
}

/* --- main ------------------------------------------------------------------- */

static double now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

int main(int argc, char **argv)
{
	const char *dev = "/dev/video0", *jpeg_path = NULL, *out_path = "out.h264";
	const char *surface_path = NULL;
	unsigned int frames = 300, gop = 60, w = 1920, h = 1080;
	struct enc_params p = { .qp = 28 };
	struct sun50i_ve_info info;
	struct sun50i_ve_config cfg = { 0 };
	struct cap cap = { .fd = -1 };
	uint8_t *jpeg_file = NULL, *stream;
	size_t jpeg_file_len = 0;
	FILE *out;
	int ve, opt;
	double t0, dec_ns = 0, enc_ns = 0, wall_ms = 0;
	uint64_t total = 0, key_total = 0;
	unsigned int frame_num = 0, idr_pic_id = 0, keys = 0, errors = 0, done = 0;
	unsigned int ref_pass = 0; /* pass to make the reference, 0: keep it */
	/* A key frame starts the stream, every gop frames, and after a failed key frame. */
	unsigned int since_key = 0;
	int need_key = 1;

	while ((opt = getopt(argc, argv, "d:j:n:q:g:cs:o:r:")) != -1) {
		switch (opt) {
		case 'd': dev = optarg; break;
		case 'j': jpeg_path = optarg; break;
		case 'n': frames = strtoul(optarg, NULL, 0); break;
		case 'q': p.qp = strtoul(optarg, NULL, 0); break;
		case 'g': gop = strtoul(optarg, NULL, 0); break;
		case 'c': p.cabac = 1; break;
		case 's': if (sscanf(optarg, "%ux%u", &w, &h) != 2) die("-s WxH"); break;
		case 'o': out_path = optarg; break;
		case 'r': surface_path = optarg; break;
		default: die("usage: see the comment at the top of ve-h264-test.c");
		}
	}
	if (p.qp > 51 || !gop || !frames)
		die("bad -q, -g or -n");

	ve = open("/dev/sun50i-ve", O_RDWR);
	if (ve < 0)
		die("/dev/sun50i-ve: %s", strerror(errno));
	memset(&info, 0, sizeof(info));
	xioctl(ve, SUN50I_VE_IOC_INFO, &info, "INFO");
	printf("engine: abi %u, caps 0x%x%s, version %08x, id %08x %08x, %u Hz\n",
	       info.abi_version, info.caps,
	       (info.caps & SUN50I_VE_CAP_IOMMU) ? " (IOMMU)" : " (NO IOMMU)",
	       info.hw_version, info.hw_id[0], info.hw_id[1], info.mod_clock_hz);
	printf("limits: %ux%u..%ux%u, encode from %ux%u, JPEG up to %u bytes, %u sessions\n",
	       info.min_width, info.min_height, info.max_width, info.max_height,
	       info.min_enc_width, info.min_enc_height, info.max_jpeg_bytes, info.max_sessions);
	if (!(info.caps & SUN50I_VE_CAP_IOMMU))
		die("refusing to test an engine that is not behind the IOMMU");

	if (jpeg_path) {
		struct stat sb;
		int fd = open(jpeg_path, O_RDONLY);

		if (fd < 0 || fstat(fd, &sb) < 0)
			die("%s: %s", jpeg_path, strerror(errno));
		jpeg_file_len = sb.st_size;
		jpeg_file = malloc(jpeg_file_len);
		if (!jpeg_file || read(fd, jpeg_file, jpeg_file_len) != (ssize_t)jpeg_file_len)
			die("cannot read %s", jpeg_path);
		close(fd);
	} else {
		cap_open(&cap, dev, &w, &h);
	}
	p.width = w;
	p.height = h;

	cfg.width = w;
	cfg.height = h;
	cfg.flags = SUN50I_VE_CONFIG_ENCODE | (p.cabac ? SUN50I_VE_CONFIG_CABAC : 0);
	cfg.num_surfaces = 1;
	if (ioctl(ve, SUN50I_VE_IOC_CONFIGURE, &cfg) < 0)
		die("CONFIGURE %ux%u: %s (%s)", w, h, strerror(errno), st_name(cfg.status));
	printf("session: %ux%u, %s, QP %u, GOP %u; surface %u bytes, stream up to %u bytes\n",
	       w, h, p.cabac ? "CABAC (Main)" : "CAVLC (Constrained Baseline)", p.qp, gop,
	       cfg.surface_bytes, cfg.stream_bytes);

	stream = malloc(cfg.stream_bytes);
	out = fopen(out_path, "wb");
	if (!stream || !out)
		die("cannot open %s", out_path);

	t0 = now_ms();
	for (unsigned int i = 0; i < frames; i++) {
		struct v4l2_buffer buf = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
					   .memory = V4L2_MEMORY_MMAP };
		struct sun50i_ve_decode d = { 0 };
		struct sun50i_ve_encode e = { 0 };
		struct bits units[3];
		uint8_t hdr[3 * SUN50I_VE_MAX_UNIT_BYTES];
		unsigned int nu = 0, off = 0;
		int key = need_key || since_key >= gop;

		if (jpeg_file) {
			d.jpeg = (uintptr_t)jpeg_file;
			d.jpeg_bytes = jpeg_file_len;
		} else {
			xioctl(cap.fd, VIDIOC_DQBUF, &buf, "VIDIOC_DQBUF");
			d.jpeg = (uintptr_t)cap.mem[buf.index];
			d.jpeg_bytes = buf.bytesused;
		}
		d.surface = 0;
		if (ioctl(ve, SUN50I_VE_IOC_DECODE, &d) < 0) {
			fprintf(stderr, "frame %u: DECODE %u bytes: %s (%s, hw 0x%x)\n", i,
				d.jpeg_bytes, strerror(errno), st_name(d.status), d.hw_status);
			errors++;
			goto requeue;
		}
		dec_ns += d.hw_time_ns;
		if (surface_path && i == 0)
			dump_surface(ve, &cfg, w, h, surface_path);

		e.flags = key ? SUN50I_VE_ENC_KEY : 0;
		e.surface = 0;
		e.reference_pass = ref_pass;
		e.qp = p.qp;
		e.deblocking_filter_idc = 0;
		memset(units, 0, sizeof(units));
		if (key) {
			frame_num = 0;
			write_sps(&units[nu++], &p);
			write_pps(&units[nu++], &p);
		}
		write_slice(&units[nu++], &p, key, frame_num, idr_pic_id, &e);
		for (unsigned int u = 0; u < nu; u++) {
			unsigned int bytes = (units[u].n + 7) / 8;

			memcpy(hdr + off, units[u].buf, bytes);
			off += bytes;
			e.unit_bits[u] = units[u].n;
		}
		e.num_units = nu;
		e.headers = (uintptr_t)hdr;
		e.stream = (uintptr_t)stream;
		e.stream_capacity = cfg.stream_bytes;
		if (ioctl(ve, SUN50I_VE_IOC_ENCODE, &e) < 0) {
			fprintf(stderr, "frame %u: ENCODE: %s (%s, hw 0x%x)\n", i,
				strerror(errno), st_name(e.status), e.hw_status);
			errors++;
			goto requeue;
		}
		enc_ns += e.hw_time_ns;
		fwrite(stream, 1, e.bytes_used, out);
		total += e.bytes_used;
		since_key++;
		if (key) {
			need_key = 0;
			since_key = 1;
			keys++;
			key_total += e.bytes_used;
			idr_pic_id = (idr_pic_id + 1) % 2;
		}
		frame_num = (frame_num + 1) % (1u << LOG2_MAX_FRAME_NUM);
		done++;
		if (i < 3 || key)
			printf("frame %u: %s jpeg %u B, decode %.2f ms, encode %.2f ms, %u B\n", i,
			       key ? "I" : "P", d.jpeg_bytes, d.hw_time_ns / 1e6,
			       e.hw_time_ns / 1e6, e.bytes_used);
		/* We send this pass, so its picture is the next frame's reference. */
		ref_pass = e.pass_id;
requeue:
		if (!jpeg_file)
			xioctl(cap.fd, VIDIOC_QBUF, &buf, "VIDIOC_QBUF");
	}
	wall_ms = now_ms() - t0;
	fclose(out);

	if (done)
		printf("\n%u frames (%u I) in %.0f ms: %.1f fps wall; engine average decode %.2f ms, "
		       "encode %.2f ms; average frame %.1f KB (I %.1f KB); %u errors\n",
		       done, keys, wall_ms, done * 1e3 / wall_ms, dec_ns / done / 1e6,
		       enc_ns / done / 1e6, total / 1024.0 / done,
		       keys ? key_total / 1024.0 / keys : 0, errors);
	printf("wrote %s (%llu bytes)\n", out_path, (unsigned long long)total);
	return errors ? 2 : 0;
}
