// Whoever runs a command, through embedded_git_run.
#include "git.h"
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
// This lives longer than a command.
#undef malloc
#undef calloc
#undef strdup
#undef free

static const embedded_git_host *host;

void host_write(int is_error, const char *text, size_t length) { host->write(host->state, is_error, text, length); }
void host_progress(const char *name, const char *phase, double done, double total, double bytes) { host->progress(host->state, name, phase, done, total, bytes); }
int host_open(const char *method, const char *address, const void *body, size_t length) { return host->open(host->state, method, address, body, length); }
int host_read(void *into, size_t length) { return host->read(host->state, into, length); }
void host_reason(char *into, size_t length) { host->reason(host->state, into, length); }
int host_input(void *into, size_t length) { return host->input ? host->input(host->state, into, length) : 0; }
int host_is_cancelled(void) { return host->is_cancelled && host->is_cancelled(host->state); }

int embedded_git_run(const char *folder, const char *home, int is_terminal, int count, const char *const *arguments, const embedded_git_host *caller)
{
	host = caller;
	char **values = calloc(count + 1, sizeof *values); // Commands change their arguments.
	for (int i = 0; i < count; i++)
		values[i] = strdup(arguments[i]);
	int code = run_command(folder, home, is_terminal, count, values);
	for (int i = 0; i < count; i++)
		free(values[i]);
	free(values);
	host = NULL;
	return code;
}

char *read_input(size_t *length)
{
	size_t space = 65536;
	char *text = command_malloc(space);
	int count;
	*length = 0;
	while ((count = host_input(text + *length, space - *length - 1)) > 0) {
		*length += count;
		if (space - *length < 4096)
			text = command_realloc(text, space *= 2);
	}
	if (count < 0)
		fail(128, "fatal: the standard input cannot be read");
	text[*length] = 0;
	return text;
}

// ---- Output

struct output {
	int is_error;
	size_t length;
	char text[65536];
};
static output_t standard, errors = { 1 };
output_t *out = &standard, *err = &errors;

void flush(output_t *output)
{
	if (output->length)
		host_write(output->is_error, output->text, output->length);
	output->length = 0;
}

void put(output_t *output, const void *bytes, size_t length)
{
	if (output->length + length > sizeof output->text)
		flush(output);
	if (length > sizeof output->text) {
		host_write(output->is_error, bytes, length);
		return;
	}
	memcpy(output->text + output->length, bytes, length);
	output->length += length;
	if (output->is_error)
		flush(output);
}

void put_text(output_t *output, const char *text) { put(output, text, strlen(text)); }
void put_char(output_t *output, char character) { put(output, &character, 1); }

void say_values(output_t *output, const char *format, va_list values)
{
	char text[2000], *longer = NULL;
	va_list again;
	va_copy(again, values);
	int length = vsnprintf(text, sizeof text, format, values);
	if (length >= (int)sizeof text && (longer = malloc(length + 1)))
		vsnprintf(longer, length + 1, format, again);
	va_end(again);
	if (length > 0) // The text may have zeros in it.
		put(output, longer ? longer : text, longer || length < (int)sizeof text ? length : sizeof text - 1);
	free(longer);
}

void say(output_t *output, const char *format, ...)
{
	va_list values;
	va_start(values, format);
	say_values(output, format, values);
	va_end(values);
}
