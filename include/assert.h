// No guard: each inclusion follows the current state of NDEBUG.
#undef assert
void _assert(const char *, const char *, unsigned);
#ifdef NDEBUG
#define assert(condition) ((void)0)
#else
#define assert(condition) ((void)((condition) || (_assert(#condition, __FILE__, __LINE__), 0)))
#endif
