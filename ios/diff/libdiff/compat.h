// Comes before each file of libdiff.
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/** Changes the size of an array and sets new elements to zero. */
static inline void *grow_array(void *array, size_t old_count, size_t count, size_t size)
{
	if (size && count > SIZE_MAX / size)
		return NULL;
	void *grown = realloc(array, count * size);
	if (grown && count > old_count)
		memset((char *)grown + old_count * size, 0, (count - old_count) * size);
	return grown;
}
#undef recallocarray
#define recallocarray grow_array
#undef reallocarray
#define reallocarray(array, count, size) grow_array(array, SIZE_MAX, count, size)
