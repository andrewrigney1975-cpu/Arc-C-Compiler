extern int buffer[4];
static int helper(void) { return 100 + buffer[2]; }
int other_helper(void) { extern int limit; return helper() + limit; }
