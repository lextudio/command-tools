#include "lines.h"
#include <arraylist.h>
#include <diff_main.h>
#include "diff_internal.h"
#include "alloc.h"

// ---- Texts ----

static bool is_space(char character) { return character == ' ' || (character >= '\t' && character <= '\r'); }

bool is_blank(const line_t *line)
{
	for (size_t i = 0; i < line->length; i++)
		if (!is_space(line->start[i]))
			return false;
	return true;
}

/** What of a line counts when spaces do not. */
static size_t reduce(char *into, const line_t *line, unsigned long flags)
{
	size_t length = line->length, reduced = 0;
	while (length && is_space(line->start[length - 1]))
		length--;
	for (size_t i = 0; i < length; i++) {
		char character = line->start[i];
		if (is_space(character) && !(flags & XDF_IGNORE_WHITESPACE)) {
			if (flags & XDF_IGNORE_WHITESPACE_CHANGE) {
				if (i && is_space(line->start[i - 1]))
					continue;
				character = ' ';
			}
		} else if (is_space(character))
			continue;
		into[reduced++] = character;
	}
	return reduced;
}

static uint64_t hash(const char *bytes, size_t length)
{
	uint64_t value = 0x9e3779b97f4a7c15 ^ length;
	for (; length >= 8; bytes += 8, length -= 8) {
		uint64_t next;
		memcpy(&next, bytes, 8);
		value = (value ^ next) * 0xff51afd7ed558ccd;
		value ^= value >> 32;
	}
	for (; length; bytes++, length--)
		value = (value ^ (unsigned char)*bytes) * 0xc4ceb9fe1a85ec53;
	return value ^ value >> 29;
}

typedef struct {
	const char *start;
	size_t length;
	uint64_t hash;
	uint32_t number; // 0: nothing here.
} entry_t;

static long count_lines(const mmfile_t *file)
{
	long count = 0;
	const char *at = file->ptr, *end = at + file->size;
	while (at < end) {
		const char *next = memchr(at, '\n', (size_t)(end - at));
		at = next ? next + 1 : end;
		count++;
	}
	return count;
}

int read_texts(text_t *texts, const mmfile_t *files, int count, unsigned long flags)
{
	size_t lines = 0, bytes = 0, places = 16;
	uint32_t numbers = 0;
	entry_t *entries = NULL;
	char *reduced = NULL, *free_space;
	int error = -1;

	memset(texts, 0, sizeof(*texts) * (size_t)count);
	for (int i = 0; i < count; i++) {
		texts[i].count = count_lines(&files[i]);
		lines += (size_t)texts[i].count;
		bytes += (size_t)files[i].size;
	}
	while (places < lines * 2)
		places *= 2;
	if (!(entries = git__calloc(places, sizeof(*entries))))
		goto done;
	flags &= XDF_WHITESPACE_FLAGS;
	if (flags && !(reduced = git__malloc(bytes + 1)))
		goto done;
	free_space = reduced;
	for (int i = 0; i < count; i++) {
		text_t *text = &texts[i];
		const char *at = files[i].ptr, *end = at + files[i].size;
		if (!(text->lines = git__calloc((size_t)text->count + 1, sizeof(line_t))) || !(text->numbers = git__calloc((size_t)text->count + 1, sizeof(uint32_t))))
			goto done;
		for (long n = 0; n < text->count; n++) {
			const char *next = memchr(at, '\n', (size_t)(end - at));
			line_t *line = &text->lines[n];
			entry_t key;
			line->start = at;
			line->length = (size_t)((next ? next + 1 : end) - at);
			at += line->length;
			key.start = line->start;
			key.length = line->length;
			if (flags) {
				key.start = free_space;
				key.length = reduce(free_space, line, flags);
				free_space += key.length;
			}
			key.hash = hash(key.start, key.length);
			size_t place = key.hash & (places - 1);
			while (entries[place].number && (entries[place].hash != key.hash || entries[place].length != key.length || memcmp(entries[place].start, key.start, key.length)))
				place = (place + 1) & (places - 1);
			if (!entries[place].number) {
				key.number = ++numbers;
				entries[place] = key;
			}
			text->numbers[n] = entries[place].number;
		}
	}
	error = 0;
done:
	git__free(entries);
	git__free(reduced);
	if (error)
		free_texts(texts, count);
	return error;
}

void free_texts(text_t *texts, int count)
{
	for (int i = 0; i < count; i++) {
		git__free(texts[i].lines);
		git__free(texts[i].numbers);
	}
	memset(texts, 0, sizeof(*texts) * (size_t)count);
}

// ---- Which lines stay: libdiff finds them ----

/** One of the two sides while they are compared. */
typedef struct {
	const text_t *text;
	long start, count;
	bool *stays; // For each line of the range.
	uint32_t *numbers; // Of the lines that libdiff gets, and where they are in the range.
	long *places;
	struct diff_atom *atoms;
	unsigned int atom_count;
} side_t;

static int take_atoms(void *side, struct diff_data *data)
{
	data->atoms.head = ((side_t *)side)->atoms;
	data->atoms.len = ((side_t *)side)->atom_count;
	return 0;
}

static const struct diff_algo_config patience, myers, myers_divided;
static const struct diff_algo_config myers = { .impl = diff_algo_myers, .permitted_state_size = 4 * 1024 * 1024, .fallback_algo = &myers_divided };
static const struct diff_algo_config myers_divided = { .impl = diff_algo_myers_divide, .inner_algo = &myers };
static const struct diff_algo_config patience = { .impl = diff_algo_patience, .inner_algo = &patience, .fallback_algo = &myers };

/** Gives a side its atoms: the lines from begin to end that the other side has too. The others cannot stay. */
static int choose_atoms(side_t *side, struct diff_data *root, long begin, long end, const uint32_t *in_other, uint32_t round)
{
	size_t room = (size_t)(end - begin) + 1;
	if (!(side->numbers = git__calloc(room, sizeof(uint32_t))) || !(side->places = git__calloc(room, sizeof(long))) || !(side->atoms = git__calloc(room, sizeof(struct diff_atom))))
		return -1;
	for (long i = begin; i < end; i++) {
		uint32_t number = side->text->numbers[side->start + i];
		if (in_other[number] != round)
			continue;
		unsigned int n = side->atom_count++;
		side->numbers[n] = number;
		side->places[n] = i;
		side->atoms[n] = (struct diff_atom) { .root = root, .pos = (off_t)(n * sizeof(uint32_t)), .at = (const uint8_t *)&side->numbers[n], .len = sizeof(uint32_t), .hash = number };
	}
	return 0;
}

static int find_lines_that_stay(side_t *left, side_t *right, unsigned long flags)
{
	long begin = 0, end_left = left->count, end_right = right->count;
	const uint32_t *l = left->text->numbers + left->start, *r = right->text->numbers + right->start;
	uint32_t *seen = NULL, highest = 0;
	int error = -1;

	while (begin < end_left && begin < end_right && l[begin] == r[begin]) {
		left->stays[begin] = right->stays[begin] = true;
		begin++;
	}
	while (end_left > begin && end_right > begin && l[end_left - 1] == r[end_right - 1])
		left->stays[--end_left] = right->stays[--end_right] = true;
	if (begin == end_left || begin == end_right)
		return 0;

	for (long i = begin; i < end_left; i++)
		highest = max(highest, l[i]);
	for (long i = begin; i < end_right; i++)
		highest = max(highest, r[i]);
	if (!(seen = git__calloc((size_t)highest + 1, sizeof(uint32_t))))
		return -1;

	struct diff_data left_data, right_data;
	for (long i = begin; i < end_right; i++)
		seen[r[i]] = 1;
	if (choose_atoms(left, &left_data, begin, end_left, seen, 1) < 0)
		goto done;
	for (long i = begin; i < end_left; i++)
		seen[l[i]] = 2;
	if (choose_atoms(right, &right_data, begin, end_right, seen, 2) < 0)
		goto done;
	if (left->atom_count && right->atom_count) {
		// Myers' way takes too long for big texts that have little in common.
		bool is_big = (double)left->atom_count * right->atom_count > 4e8;
		struct diff_config config = { .atomize_func = take_atoms, .algo = is_big || flags & XDF_PATIENCE_DIFF ? &patience : &myers, .max_recursion_depth = 1024 };
		config.atomize_func_data = left;
		diff_atomize_file(&left_data, &config, NULL, (const uint8_t *)left->numbers, (off_t)(left->atom_count * sizeof(uint32_t)), 0);
		config.atomize_func_data = right;
		diff_atomize_file(&right_data, &config, NULL, (const uint8_t *)right->numbers, (off_t)(right->atom_count * sizeof(uint32_t)), 0);
		struct diff_result *result = diff_main(&config, &left_data, &right_data);
		bool failed = !result || result->rc != DIFF_RC_OK;
		for (unsigned int i = 0; !failed && i < result->chunks.len; i++) {
			const struct diff_chunk *chunk = &result->chunks.head[i];
			if (!chunk->left_count || !chunk->right_count)
				continue;
			long in_left = chunk->left_start - left->atoms, in_right = chunk->right_start - right->atoms;
			for (unsigned int n = 0; n < chunk->left_count; n++)
				left->stays[left->places[in_left + n]] = right->stays[right->places[in_right + n]] = true;
		}
		diff_result_free(result);
		if (failed)
			goto done;
	}
	error = 0;
done:
	git__free(seen);
	return error;
}

// ---- Changes ----

static int add_change(changes_t *changes, long old_start, long old_count, long new_start, long new_count)
{
	if (changes->count == changes->allocated) {
		size_t room = changes->allocated ? changes->allocated * 2 : 16;
		change_t *items = git__realloc(changes->items, room * sizeof(change_t));
		if (!items)
			return -1;
		changes->items = items;
		changes->allocated = room;
	}
	changes->items[changes->count++] = (change_t) { old_start, old_count, new_start, new_count };
	return 0;
}

/** The width of what a line begins with, or -1 for a blank one. */
static int get_indent(const line_t *line)
{
	int width = 0;
	for (size_t i = 0; i < line->length && i < 400; i++) {
		if (line->start[i] == ' ')
			width++;
		else if (line->start[i] == '\t')
			width += 8 - width % 8;
		else if (!is_space(line->start[i]))
			return width;
	}
	return -1;
}

/** How bad it is when a change begins or ends before this line. */
static long rate_boundary(const text_t *text, long at)
{
	int blank_after = 0, blank_before = 0, after = -1, before = -1;
	for (long i = at; i < text->count && blank_after < 20 && (after = get_indent(&text->lines[i])) < 0; i++)
		blank_after++;
	for (long i = at - 1; i >= 0 && blank_before < 20 && (before = get_indent(&text->lines[i])) < 0; i--)
		blank_before++;
	if (at >= text->count)
		return -100;
	long rate = 10 * max(after, 0) - 10 * min(blank_after + blank_before, 3);
	if (!blank_after && !blank_before) // In the middle of something, or even before its end.
		rate += after > before ? 20 : after < before ? 40 : 25;
	else if (!blank_after)
		rate -= 10;
	return rate;
}

/** Takes the change to the place where a person would see it: around whole blocks. */
static void move_change(const text_t *text, change_t *change, bool is_new, long up, long down)
{
	long start = is_new ? change->new_start : change->old_start, count = is_new ? change->new_count : change->old_count;
	long best = 0, best_rate = LONG_MAX;
	for (long by = max(-up, down - 1000); by <= down; by++) {
		long rate = rate_boundary(text, start + by) + rate_boundary(text, start + by + count);
		if (rate <= best_rate) {
			best_rate = rate;
			best = by;
		}
	}
	change->old_start += best;
	change->new_start += best;
}

/**
 * Lines that were added or removed beside equal ones can be taken a few lines earlier or later. A change goes where it makes one with another change.
 * Otherwise it goes as far down as it can, or, for a reader, to a good place.
 */
static void arrange(changes_t *changes, const text_t *old_text, long old_begin, long old_end, const text_t *new_text, bool is_for_reader)
{
	size_t kept = 0;
	for (size_t i = 0; i < changes->count; i++) {
		change_t change = changes->items[i];
		for (;;) {
			bool is_new = !change.old_count;
			const text_t *text = is_new ? new_text : old_text;
			long start = is_new ? change.new_start : change.old_start, end = start + (is_new ? change.new_count : change.old_count);
			long room_up = change.old_start - (kept ? changes->items[kept - 1].old_start + changes->items[kept - 1].old_count : old_begin);
			long room_down = (i + 1 < changes->count ? changes->items[i + 1].old_start : old_end) - change.old_start - change.old_count;
			long up = 0, down = 0;
			if (change.old_count && change.new_count) {
				if (room_up || !kept)
					break;
			} else {
				while (up < room_up && text->numbers[start - 1 - up] == text->numbers[end - 1 - up])
					up++;
				while (down < room_down && text->numbers[start + down] == text->numbers[end + down])
					down++;
			}
			if (i + 1 < changes->count && down == room_down) { // It meets the next one.
				change_t *next = &changes->items[++i];
				change.old_start += down;
				change.new_start += down;
				change.old_count += next->old_count;
				change.new_count += next->new_count;
			} else if (kept && up == room_up) {
				change_t *last = &changes->items[--kept];
				change.old_count += last->old_count;
				change.new_count += last->new_count;
				change.old_start = last->old_start;
				change.new_start = last->new_start;
			} else {
				move_change(text, &change, is_new, is_for_reader ? up : -down, down);
				break;
			}
		}
		changes->items[kept++] = change;
	}
	changes->count = kept;
}

int find_changes(changes_t *changes, const text_t *old_text, long old_start, long old_count, const text_t *new_text, long new_start, long new_count, unsigned long flags)
{
	side_t left = { .text = old_text, .start = old_start, .count = old_count }, right = { .text = new_text, .start = new_start, .count = new_count };
	int error = -1;
	memset(changes, 0, sizeof(*changes));
	left.stays = git__calloc((size_t)old_count + 1, sizeof(bool));
	right.stays = git__calloc((size_t)new_count + 1, sizeof(bool));
	if (!left.stays || !right.stays || find_lines_that_stay(&left, &right, flags) < 0)
		goto done;
	for (long l = 0, r = 0; l < old_count || r < new_count;) {
		long from_l = l, from_r = r;
		while (l < old_count && !left.stays[l])
			l++;
		while (r < new_count && !right.stays[r])
			r++;
		if ((l > from_l || r > from_r) && add_change(changes, old_start + from_l, l - from_l, new_start + from_r, r - from_r) < 0)
			goto done;
		while (l < old_count && r < new_count && left.stays[l] && right.stays[r]) {
			l++;
			r++;
		}
	}
	arrange(changes, old_text, old_start, old_start + old_count, new_text, flags & XDF_INDENT_HEURISTIC);
	error = 0;
done:
	for (side_t *side = &left; side; side = side == &left ? &right : NULL) {
		git__free(side->stays);
		git__free(side->numbers);
		git__free(side->places);
		git__free(side->atoms);
	}
	if (error) {
		git__free(changes->items);
		memset(changes, 0, sizeof(*changes));
	}
	return error;
}
