// A comparison as the hunks of a patch.
#include "lines.h"
#include "alloc.h"

static const char no_end[] = "\n\\ No newline at end of file\n";

static int put_line(xdemitcb_t *callback, char sign, const line_t *line)
{
	mmbuffer_t parts[3] = { { &sign, 1 }, { (char *)line->start, (long)line->length }, { (char *)no_end, sizeof(no_end) - 1 } };
	return callback->out_line(callback->priv, parts, line->length && line->start[line->length - 1] == '\n' ? 2 : 3);
}

static int put_lines(xdemitcb_t *callback, char sign, const text_t *text, long start, long end)
{
	for (; start < end; start++)
		if (put_line(callback, sign, &text->lines[start]))
			return -1;
	return 0;
}

/** A range as a header has it: a line before it when it is empty, and no number of lines when it is one. */
static int write_range(char *into, size_t size, char sign, long start, long count)
{
	return count == 1 ? snprintf(into, size, "%c%ld", sign, start + 1) : snprintf(into, size, "%c%ld,%ld", sign, count ? start + 1 : start, count);
}

typedef struct {
	char name[80];
	long length, searched; // Up to which line of the old text.
} function_t;

/** The last function that begins before a line. */
static void find_function(function_t *function, const text_t *text, long before, const xdemitconf_t *configuration)
{
	for (long i = before - 1; i >= function->searched; i--) {
		char name[sizeof(function->name)];
		long length = configuration->find_func(text->lines[i].start, (long)text->lines[i].length, name, sizeof(name), configuration->find_func_priv);
		if (length >= 0) {
			function->length = min(length, (long)sizeof(name));
			memcpy(function->name, name, (size_t)function->length);
			break;
		}
	}
	function->searched = max(function->searched, before);
}

static bool are_blank(const text_t *text, long start, long count)
{
	for (long i = start; i < start + count; i++)
		if (!is_blank(&text->lines[i]))
			return false;
	return true;
}

static int put_hunks(const text_t *old_text, const text_t *new_text, const changes_t *changes, unsigned long flags, const xdemitconf_t *configuration, xdemitcb_t *callback)
{
	function_t function = { .length = 0 };
	long context = max(configuration->ctxlen, 0), between = max(configuration->interhunkctxlen, 0);
	for (size_t first = 0, next; first < changes->count; first = next) {
		const change_t *change = &changes->items[first], *last = change;
		bool is_shown = false;
		for (next = first; next < changes->count; next++) {
			const change_t *candidate = &changes->items[next];
			if (next > first && candidate->old_start - last->old_start - last->old_count > 2 * context + between)
				break;
			last = candidate;
			is_shown |= !(flags & XDF_IGNORE_BLANK_LINES) || !are_blank(old_text, last->old_start, last->old_count) || !are_blank(new_text, last->new_start, last->new_count);
		}
		if (!is_shown)
			continue;

		long before = min(context, change->old_start), after = min(context, old_text->count - last->old_start - last->old_count);
		long old_start = change->old_start - before, old_end = last->old_start + last->old_count + after;
		long new_start = change->new_start - before, new_end = last->new_start + last->new_count + after;
		char header[200];
		int length = 3;
		memcpy(header, "@@ ", 3);
		length += write_range(header + length, sizeof(header) - (size_t)length, '-', old_start, old_end - old_start);
		header[length++] = ' ';
		length += write_range(header + length, sizeof(header) - (size_t)length, '+', new_start, new_end - new_start);
		memcpy(header + length, " @@", 3);
		length += 3;
		if (configuration->flags & XDL_EMIT_FUNCNAMES && configuration->find_func) {
			find_function(&function, old_text, old_start, configuration);
			if (function.length) {
				header[length++] = ' ';
				memcpy(header + length, function.name, (size_t)function.length);
				length += (int)function.length;
			}
		}
		header[length++] = '\n';
		mmbuffer_t part = { header, length };
		if (callback->out_line(callback->priv, &part, 1))
			return -1;

		long at = new_start;
		for (; change <= last; change++) {
			if (put_lines(callback, ' ', new_text, at, change->new_start) ||
				put_lines(callback, '-', old_text, change->old_start, change->old_start + change->old_count) ||
				put_lines(callback, '+', new_text, change->new_start, change->new_start + change->new_count))
				return -1;
			at = change->new_start + change->new_count;
		}
		if (put_lines(callback, ' ', new_text, at, new_end))
			return -1;
	}
	return 0;
}

int xdl_diff(mmfile_t *old_text, mmfile_t *new_text, const xpparam_t *parameters, const xdemitconf_t *configuration, xdemitcb_t *callback)
{
	unsigned long flags = parameters->flags | XDF_INDENT_HEURISTIC;
	mmfile_t files[2] = { *old_text, *new_text };
	text_t texts[2];
	changes_t changes = { NULL };
	int error;
	if (read_texts(texts, files, 2, flags) < 0)
		return -1;
	error = find_changes(&changes, &texts[0], 0, texts[0].count, &texts[1], 0, texts[1].count, flags);
	if (!error && configuration->hunk_func) {
		for (size_t i = 0; !error && i < changes.count; i++) {
			const change_t *change = &changes.items[i];
			error = configuration->hunk_func(change->old_start, change->old_count, change->new_start, change->new_count, callback->priv) ? -1 : 0;
		}
	} else if (!error)
		error = put_hunks(&texts[0], &texts[1], &changes, flags, configuration, callback);
	git__free(changes.items);
	free_texts(texts, 2);
	return error;
}
