#define LIMIT 9 // another file's macros are its own
#include "shapes.h"
int area(const struct shape *s) { return s->w * s->h; }
int helper(int limit) { return limit - LIMIT; }
