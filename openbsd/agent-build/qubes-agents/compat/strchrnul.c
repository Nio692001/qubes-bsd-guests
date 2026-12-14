/* Lab: strchrnul(3) as in glibc and FreeBSD. */
#include <string.h>

char *
strchrnul(const char *s, int c)
{
    while (*s != '\0' && *s != (char)c)
        s++;
    return ((char *)s);
}
