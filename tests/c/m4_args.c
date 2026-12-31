int printf(const char *, ...);
int main(int argc, char **argv) { char *end = argv[0]; while (*end) end++; printf("%d %s\n", argc, end - 4); return argc * 3; }
