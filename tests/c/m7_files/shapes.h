#ifndef SHAPES_H
#define SHAPES_H
struct shape { int w, h; };
int area(const struct shape *);
int helper(int);
#ifndef LIMIT
#define LIMIT 9
#endif
#endif
