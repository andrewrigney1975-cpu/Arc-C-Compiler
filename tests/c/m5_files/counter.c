struct counter { int n; const char *name; };
struct counter shared[] = {{10, "ten"}, {20, "twenty"}, {30, "thirty"}};
int total;
int limit = sizeof shared / sizeof shared[0];
int bump(struct counter *c, int by) { total += by; return c->n += by; }
