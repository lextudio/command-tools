/*
 * What libgit2 calls to compare and to merge texts, under the names that it uses. libgit2 has LibXDiff for this, which is under the LGPL. This is
 * written anew: from the calls in libgit2, from git's documentation and from what git answers, without LibXDiff's sources.
 */
#pragma once

typedef struct {
	char *ptr;
	long size;
} mmfile_t;

typedef struct {
	char *ptr;
	long size;
} mmbuffer_t;

// xpparam_t.flags
#define XDF_NEED_MINIMAL 0x01 // Always so.
#define XDF_IGNORE_WHITESPACE 0x02
#define XDF_IGNORE_WHITESPACE_CHANGE 0x04
#define XDF_IGNORE_WHITESPACE_AT_EOL 0x08
#define XDF_WHITESPACE_FLAGS (XDF_IGNORE_WHITESPACE | XDF_IGNORE_WHITESPACE_CHANGE | XDF_IGNORE_WHITESPACE_AT_EOL)
#define XDF_IGNORE_BLANK_LINES 0x10
#define XDF_PATIENCE_DIFF 0x20
#define XDF_INDENT_HEURISTIC 0x40 // Always so in xdl_diff, as in git.

// xdemitconf_t.flags
#define XDL_EMIT_FUNCNAMES 0x01

typedef struct {
	unsigned long flags;
} xpparam_t;

/** Writes the name of the function that begins in a line, and gives its length, or -1. */
typedef long (*xdl_find_func_t)(const char *line, long length, char *name, long size, void *priv);
/** Gets one change: the first line, counted from 0, and the number of lines, in the old and in the new text. */
typedef int (*xdl_hunk_func_t)(long old_start, long old_count, long new_start, long new_count, void *priv);

typedef struct {
	long ctxlen, interhunkctxlen;
	unsigned long flags;
	xdl_find_func_t find_func;
	void *find_func_priv;
	xdl_hunk_func_t hunk_func; // Instead of out_line.
} xdemitconf_t;

typedef struct {
	void *priv;
	/** Gets the header of a hunk, or the sign of a line, the line, and, if it has no end, what a patch says then. Another answer than 0 ends it. */
	int (*out_line)(void *priv, mmbuffer_t *parts, int count);
} xdemitcb_t;

/** Compares two texts line by line. Gives 0, or -1 if there is no memory or a callback ended it. */
int xdl_diff(mmfile_t *old_text, mmfile_t *new_text, const xpparam_t *parameters, const xdemitconf_t *configuration, xdemitcb_t *callback);

// xmparam_t.level
#define XDL_MERGE_ZEALOUS 2       // Lines that both sides have are not in a conflict.
#define XDL_MERGE_ZEALOUS_ALNUM 3 // The same, but lines without letters and digits do not divide a conflict.
// xmparam_t.favor
#define XDL_MERGE_FAVOR_OURS 1
#define XDL_MERGE_FAVOR_THEIRS 2
#define XDL_MERGE_FAVOR_UNION 3
// xmparam_t.style
#define XDL_MERGE_DIFF3 1
#define XDL_MERGE_ZEALOUS_DIFF3 2

typedef struct {
	xpparam_t xpp;
	int marker_size; // 0: seven characters.
	int level, favor, style;
	const char *ancestor, *file1, *file2; // The names after the markers. NULL: none.
} xmparam_t;

/** Merges two texts that were made from another one. Gives the number of conflicts, or -1 if there is no memory. git__free frees the result. */
int xdl_merge(mmfile_t *base, mmfile_t *ours, mmfile_t *theirs, const xmparam_t *parameters, mmbuffer_t *result);
