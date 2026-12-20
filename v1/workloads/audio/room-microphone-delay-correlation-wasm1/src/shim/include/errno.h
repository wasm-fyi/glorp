#ifndef _GLORP_ERRNO_H
#define _GLORP_ERRNO_H
extern int glorp_errno;
#define errno glorp_errno
#define EINVAL 22
#define ENOMEM 12
#define ERANGE 34
#define EDOM   33
#endif
