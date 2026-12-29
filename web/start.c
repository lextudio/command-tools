/* Linked into every program: WASI gives it no current folder, so it goes to that of the shell before main. */
#include <stdlib.h>
#include <unistd.h>

__attribute__((constructor)) static void go_to_folder(void)
{
	const char *folder = getenv("PWD");
	if (folder != NULL)
		(void)!chdir(folder);
}
