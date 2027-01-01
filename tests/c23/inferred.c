// typeof, auto and nullptr.
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#define NAME(x) _Generic((x), signed char: "signed char", char: "char", short: "short", int: "int", unsigned: "unsigned", long long: "long long", \
    unsigned long long: "unsigned long long", float: "float", double: "double", int *: "int *", const int *: "const int *", int **: "int **", \
    const int *const *: "const int *const *", const int **: "const int **", char *: "char *", const char *: "const char *", \
    int (*)[3]: "int (*)[3]", const int (*)[3]: "const int (*)[3]", int (*)(int): "int (*)(int)", struct pair: "struct pair", \
    struct pair *: "struct pair *", void *: "void *", nullptr_t: "nullptr_t", double (*)(double, int): "double (*)(double, int)", default: "other")
#define SHOW(x) printf("%-22s %d %s\n", #x, (int)sizeof(x), NAME(x))
#define SWAP(a, b) do { typeof(a) old = a; a = b; b = old; } while (0)
struct pair { int a; const int b; signed char c; int list[3]; struct pair *next; };
static const int limit = 10;
static int numbers[] = {1, 2, 3, 4, 5};
typeof(limit) other_limit = 20;
typeof(numbers) copy = {9, 8, 7};
typeof(numbers[0]) *first = numbers;
typedef typeof(&limit) view;
typedef typeof(int (*)[3]) rows;
static auto count = sizeof numbers / sizeof numbers[0];
static auto text = "hello";
constexpr auto size = 3;
constexpr typeof(size) twice = size * 2;
static typeof(1.0f) table[twice + 1] = {[size] = 2.5f};
typeof(table) *whole = &table;
int unused(void);
typeof(unused()) from_unused = 4;
struct holder { typeof(numbers) all; typeof(struct pair *) link; typeof(1ull) bits : size; typeof_unqual(limit) plain; };
static typeof(int) square(typeof(int) x) { return x * x; }
static typeof(1.5) scale(typeof(1.5) x, typeof(size) by) { return x * by; }
static int total(typeof(numbers) all, typeof(square) f) { SHOW(all); SHOW(f); return f(all[4]); }
static typeof(square) *choose(nullptr_t none) { SHOW(none); return none == nullptr ? square : nullptr; }
int main(void) {
    int x = 5, y = 6;
    const int fixed = 7;
    auto a = x; auto b = a + 1.5; auto c = &fixed; auto d = &a; auto e = &c; auto f = square; auto g = numbers; auto h = 'x'; auto i = fixed;
    SHOW(a); SHOW(b); SHOW(c); SHOW(d); SHOW(e); SHOW(f); SHOW(g); SHOW(h); SHOW(i); SHOW(count); SHOW(text);
    i++;
    typeof(x) p = 1, *q = &p, r[3] = {1, 2, 3}, (*s)[3] = &r;
    const typeof(x) t = 2; typeof(fixed) *u = &t; typeof(const int *) v = u; typeof(q) *w = &q; typeof(typeof(x) *) z = q;
    SHOW(p); SHOW(q); SHOW(r); SHOW(&r); SHOW(s); SHOW(&t); SHOW(u); SHOW(v); SHOW(w); SHOW(z);
    typeof_unqual(fixed) free = 1; free = 2; typeof(r) many[2] = {{1, 2, 3}, {4, 5, 6}};
    SHOW(&free); SHOW(many); SHOW(many[1]); SHOW((typeof(x) *)nullptr); SHOW((typeof(b))x); SHOW(&other_limit); SHOW(first); SHOW((view)0); SHOW((rows)0);
    struct pair one = {1, 2, 3, {4, 5, 6}, nullptr}; auto two = &one; auto three = *two; typeof(two->list) inside = {7};
    SHOW(two); SHOW(three); SHOW(&two->b); SHOW(inside); SHOW(two->c); SHOW(scale); SHOW(nullptr); SHOW(x ? nullptr : q); SHOW(x ? c : nullptr);
    typeof(one.c) small = 300 % 128; typeof(two->next) link = two; SHOW(small); SHOW(link); SHOW((typeof(small))1);
    SWAP(x, y); SWAP(d, q);
    printf("%d %d %d %d %d\n", x, y, *d, *q, three.list[2]);
    printf("%d %d %d %d %g\n", other_limit, copy[1], first[2], (int)(sizeof copy / sizeof *copy), (*whole)[size]);
    printf("%d %d %d %g\n", from_unused, size, twice, scale(1.5, 2));
    printf("%d\n", total(numbers, square));
    printf("%d\n", choose(nullptr)(9));
    for (auto n = 0; n < 2; n++) { auto inner = n * 2ll; printf("%lld ", inner); SHOW(inner); }
    return nullptr == (void *)0 && !nullptr ? (int)strlen(text) : 1;
}
