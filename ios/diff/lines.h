// Texts as lines, and the changes between them.
#pragma once
#include "git2_util.h"
#include "xdiff.h"

typedef struct {
	const char *start;
	size_t length; // With its end.
} line_t;

typedef struct {
	line_t *lines;
	uint32_t *numbers; // Equal lines have the same, in all texts of one call of read_texts.
	long count;
} text_t;

/** Lines that others stand for: where, from 0, and how many, in the old and in the new text. */
typedef struct {
	long old_start, old_count, new_start, new_count;
} change_t;

typedef struct {
	change_t *items;
	size_t count, allocated;
} changes_t;

int read_texts(text_t *texts, const mmfile_t *files, int count, unsigned long flags);
void free_texts(text_t *texts, int count);

/** Compares ranges of two texts. The changes count from the begin of the texts. */
int find_changes(changes_t *changes, const text_t *old_text, long old_start, long old_count, const text_t *new_text, long new_start, long new_count, unsigned long flags);
bool is_blank(const line_t *line);
