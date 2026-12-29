// Two texts that were made from another one, as one text.
#include "lines.h"
#include "alloc.h"

enum { BASE, OURS, THEIRS };

typedef struct {
	long start, end;
} range_t;

/** A piece of the result: lines of one side, or a conflict. */
typedef struct {
	bool is_conflict;
	int side;
	range_t ranges[3];
} piece_t;

typedef struct {
	const xmparam_t *parameters;
	text_t texts[3];
	piece_t *pieces;
	size_t count, room;
	char *bytes;
	size_t length, allocated;
	int conflicts;
	bool failed;
} merge_t;

static void put(merge_t *merge, const char *bytes, size_t length)
{
	if (merge->failed || !length)
		return;
	if (length > merge->allocated - merge->length) {
		size_t room = max(merge->allocated * 2, merge->length + length + 1024);
		char *moved = git__realloc(merge->bytes, room);
		if (!moved) {
			merge->failed = true;
			return;
		}
		merge->bytes = moved;
		merge->allocated = room;
	}
	memcpy(merge->bytes + merge->length, bytes, length);
	merge->length += length;
}

static void add_piece(merge_t *merge, piece_t piece)
{
	if (merge->failed)
		return;
	if (merge->count == merge->room) {
		size_t room = merge->room ? merge->room * 2 : 64;
		piece_t *moved = git__realloc(merge->pieces, room * sizeof(piece_t));
		if (!moved) {
			merge->failed = true;
			return;
		}
		merge->pieces = moved;
		merge->room = room;
	}
	merge->pieces[merge->count++] = piece;
}

static void add_lines(merge_t *merge, int side, range_t range)
{
	piece_t piece = { .side = side };
	piece.ranges[side] = range;
	if (range.start < range.end)
		add_piece(merge, piece);
}

static void add_conflict(merge_t *merge, const range_t *ranges)
{
	add_piece(merge, (piece_t) { .is_conflict = true, .ranges = { ranges[BASE], ranges[OURS], ranges[THEIRS] } });
}

static void put_lines(merge_t *merge, int side, range_t range)
{
	if (range.start < range.end) {
		const line_t *first = &merge->texts[side].lines[range.start], *last = &merge->texts[side].lines[range.end - 1];
		if (merge->length && merge->bytes[merge->length - 1] != '\n') // The last line of another side, which had no end.
			put(merge, "\n", 1);
		put(merge, first->start, (size_t)(last->start + last->length - first->start));
	}
}

static int ends_with_return(const text_t *text, long line)
{
	if (line < 0 || line >= text->count)
		return -1;
	const line_t *l = &text->lines[line];
	if (l->start[l->length - 1] != '\n')
		return line ? ends_with_return(text, line - 1) : -1;
	return l->length > 1 && l->start[l->length - 2] == '\r';
}

/** The end that the markers of a conflict get: that of the lines before it in the base, if no side has another. */
static const char *get_line_end(const merge_t *merge, const range_t *ranges)
{
	int answers[3];
	for (int side = BASE; side <= THEIRS; side++)
		answers[side] = ends_with_return(&merge->texts[side], ranges[side].start ? ranges[side].start - 1 : 0);
	return answers[BASE] > 0 && answers[OURS] && answers[THEIRS] ? "\r\n" : "\n";
}

/** Ends the last line, if it has no end, since something follows. */
static void end_line(merge_t *merge, int side, range_t range, const char *end)
{
	if (range.start < range.end) {
		const line_t *last = &merge->texts[side].lines[range.end - 1];
		if (last->start[last->length - 1] != '\n')
			put(merge, end, strlen(end));
	}
}

static void put_marker(merge_t *merge, char character, const char *name, const char *end)
{
	int size = merge->parameters->marker_size > 0 ? merge->parameters->marker_size : 7;
	for (int i = 0; i < size; i++)
		put(merge, &character, 1);
	if (name) {
		put(merge, " ", 1);
		put(merge, name, strlen(name));
	}
	put(merge, end, strlen(end));
}

static void put_conflict(merge_t *merge, const range_t *ranges)
{
	const xmparam_t *parameters = merge->parameters;
	const char *end = get_line_end(merge, ranges);
	switch (parameters->favor) {
	case XDL_MERGE_FAVOR_OURS:
		put_lines(merge, OURS, ranges[OURS]);
		return;
	case XDL_MERGE_FAVOR_THEIRS:
		put_lines(merge, THEIRS, ranges[THEIRS]);
		return;
	case XDL_MERGE_FAVOR_UNION:
		put_lines(merge, OURS, ranges[OURS]);
		if (ranges[THEIRS].start < ranges[THEIRS].end)
			end_line(merge, OURS, ranges[OURS], end);
		put_lines(merge, THEIRS, ranges[THEIRS]);
		return;
	}
	merge->conflicts++;
	put_marker(merge, '<', parameters->file1, end);
	put_lines(merge, OURS, ranges[OURS]);
	end_line(merge, OURS, ranges[OURS], end);
	if (parameters->style) {
		put_marker(merge, '|', parameters->ancestor, end);
		put_lines(merge, BASE, ranges[BASE]);
		end_line(merge, BASE, ranges[BASE], end);
	}
	put_marker(merge, '=', NULL, end);
	put_lines(merge, THEIRS, ranges[THEIRS]);
	end_line(merge, THEIRS, ranges[THEIRS], end);
	put_marker(merge, '>', parameters->file2, end);
}

static bool have_letters(const text_t *text, long start, long end)
{
	for (; start < end; start++)
		for (size_t i = 0; i < text->lines[start].length; i++)
			if (git__isalnum(text->lines[start].start[i]))
				return true;
	return false;
}

static bool are_equal(const merge_t *merge, int side, range_t range, int other, range_t other_range)
{
	return range.end - range.start == other_range.end - other_range.start &&
		!memcmp(merge->texts[side].numbers + range.start, merge->texts[other].numbers + other_range.start, (size_t)(range.end - range.start) * sizeof(uint32_t));
}

/** A part that both sides changed. */
static void put_both(merge_t *merge, const range_t *ranges)
{
	const text_t *ours = &merge->texts[OURS], *theirs = &merge->texts[THEIRS];
	range_t o = ranges[OURS], t = ranges[THEIRS];
	if (are_equal(merge, OURS, o, THEIRS, t) || are_equal(merge, BASE, ranges[BASE], THEIRS, t)) {
		add_lines(merge, OURS, o);
		return;
	}
	if (are_equal(merge, BASE, ranges[BASE], OURS, o)) {
		add_lines(merge, THEIRS, t);
		return;
	}
	if (merge->parameters->style == XDL_MERGE_DIFF3) {
		add_conflict(merge, ranges);
		return;
	}
	if (merge->parameters->style) { // Without what both begin and end with.
		range_t less[3] = { ranges[BASE], o, t };
		while (less[OURS].start < o.end && less[THEIRS].start < t.end && ours->numbers[less[OURS].start] == theirs->numbers[less[THEIRS].start])
			less[OURS].start++, less[THEIRS].start++;
		while (less[OURS].end > less[OURS].start && less[THEIRS].end > less[THEIRS].start && ours->numbers[less[OURS].end - 1] == theirs->numbers[less[THEIRS].end - 1])
			less[OURS].end--, less[THEIRS].end--;
		add_lines(merge, OURS, (range_t) { o.start, less[OURS].start });
		add_conflict(merge, less);
		add_lines(merge, OURS, (range_t) { less[OURS].end, o.end });
		return;
	}

	changes_t changes;
	if (find_changes(&changes, ours, o.start, o.end - o.start, theirs, t.start, t.end - t.start, merge->parameters->xpp.flags) < 0) {
		merge->failed = true;
		return;
	}
	long at = o.start;
	for (size_t i = 0; i < changes.count; i++) {
		const change_t *change = &changes.items[i];
		range_t less[3] = { ranges[BASE], { change->old_start, change->old_start + change->old_count }, { change->new_start, change->new_start + change->new_count } };
		add_lines(merge, OURS, (range_t) { at, less[OURS].start });
		add_conflict(merge, less);
		at = less[OURS].end;
	}
	add_lines(merge, OURS, (range_t) { at, o.end });
	git__free(changes.items);
}

/** Puts the changes of both sides together where they meet: lines that lie side by side belong together too. */
static void merge_changes(merge_t *merge, const changes_t *ours, const changes_t *theirs)
{
	const changes_t *sides[3] = { NULL, ours, theirs };
	size_t next[3] = { 0, 0, 0 };
	long at = 0, moved[3] = { 0, 0, 0 }; // Up to which line of the base it is done, and how many more lines a side has up to there.
	while (next[OURS] < ours->count || next[THEIRS] < theirs->count) {
		int first = next[OURS] >= ours->count || (next[THEIRS] < theirs->count && theirs->items[next[THEIRS]].old_start < ours->items[next[OURS]].old_start) ? THEIRS : OURS;
		long start = sides[first]->items[next[first]].old_start, end = start;
		long before[3] = { 0, moved[OURS], moved[THEIRS] };
		bool has[3] = { false, false, false };
		for (bool is_more = true; is_more;) {
			is_more = false;
			for (int side = OURS; side <= THEIRS; side++) {
				while (next[side] < sides[side]->count && sides[side]->items[next[side]].old_start <= end) {
					const change_t *change = &sides[side]->items[next[side]++];
					end = max(end, change->old_start + change->old_count);
					moved[side] += change->new_count - change->old_count;
					has[side] = is_more = true;
				}
			}
		}
		range_t ranges[3] = { { start, end }, { start + before[OURS], end + moved[OURS] }, { start + before[THEIRS], end + moved[THEIRS] } };
		add_lines(merge, OURS, (range_t) { at + before[OURS], ranges[OURS].start });
		if (has[OURS] && has[THEIRS])
			put_both(merge, ranges);
		else
			add_lines(merge, has[OURS] ? OURS : THEIRS, ranges[has[OURS] ? OURS : THEIRS]);
		at = end;
	}
	add_lines(merge, OURS, (range_t) { at + moved[OURS], merge->texts[OURS].count });
}

/** Whether nothing but a few lines that both sides have is between two conflicts: they are easier to read as one. */
static bool belong_together(const merge_t *merge, const piece_t *first, const piece_t *second)
{
	range_t ours = { first->ranges[OURS].end, second->ranges[OURS].start }, theirs = { first->ranges[THEIRS].end, second->ranges[THEIRS].start };
	return !merge->parameters->style && are_equal(merge, OURS, ours, THEIRS, theirs) &&
		(ours.end - ours.start <= 3 || (merge->parameters->level >= XDL_MERGE_ZEALOUS_ALNUM && !have_letters(&merge->texts[OURS], ours.start, ours.end)));
}

static void put_pieces(merge_t *merge)
{
	for (size_t i = 0; i < merge->count; i++) {
		piece_t piece = merge->pieces[i];
		if (!piece.is_conflict) {
			put_lines(merge, piece.side, piece.ranges[piece.side]);
			continue;
		}
		for (size_t next = i + 1; next < merge->count; next++) {
			const piece_t *other = &merge->pieces[next];
			if (!other->is_conflict)
				continue;
			if (!belong_together(merge, &piece, other))
				break;
			for (int side = BASE; side <= THEIRS; side++)
				piece.ranges[side].end = other->ranges[side].end;
			i = next;
		}
		put_conflict(merge, piece.ranges);
	}
}

int xdl_merge(mmfile_t *base, mmfile_t *ours, mmfile_t *theirs, const xmparam_t *parameters, mmbuffer_t *result)
{
	mmfile_t files[3] = { *base, *ours, *theirs };
	merge_t merge = { .parameters = parameters };
	changes_t changes[3] = { { NULL } };
	memset(result, 0, sizeof(*result));
	if (read_texts(merge.texts, files, 3, parameters->xpp.flags) < 0)
		return -1;
	merge.failed = true;
	if (!find_changes(&changes[OURS], &merge.texts[BASE], 0, merge.texts[BASE].count, &merge.texts[OURS], 0, merge.texts[OURS].count, parameters->xpp.flags) &&
		!find_changes(&changes[THEIRS], &merge.texts[BASE], 0, merge.texts[BASE].count, &merge.texts[THEIRS], 0, merge.texts[THEIRS].count, parameters->xpp.flags)) {
		merge.failed = false;
		merge_changes(&merge, &changes[OURS], &changes[THEIRS]);
		put_pieces(&merge);
		if (!merge.bytes && !(merge.bytes = git__calloc(1, 1))) // An empty text is one too.
			merge.failed = true;
	}
	git__free(changes[OURS].items);
	git__free(changes[THEIRS].items);
	git__free(merge.pieces);
	free_texts(merge.texts, 3);
	if (merge.failed || merge.length > LONG_MAX) {
		git__free(merge.bytes);
		return -1;
	}
	result->ptr = merge.bytes;
	result->size = (long)merge.length;
	return merge.conflicts;
}
