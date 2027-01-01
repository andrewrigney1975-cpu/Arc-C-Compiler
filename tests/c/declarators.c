// A declarator in parentheses right after a type's name, at file scope.
#include <stdio.h>
struct pair { int a, b; };
typedef int number;
static struct pair make(int a) { struct pair p = {a, a + 1}; return p; }
static number twice(number n) { return 2 * n; }
static struct pair (*maker)(int) = make;
static number (*action)(number) = twice;
static struct pair rows[2][3] = {{{1, 2}, {3, 4}, {5, 6}}, {{7, 8}}};
static struct pair (*row)[3] = rows;
static number (*(*chooser)(int))(number);
static number (*choose(int n))(number) { return n ? twice : 0; }
number (*both[2])(number) = {twice, twice};
int main(void) {
    chooser = choose;
    printf("%d %d %d %d %d\n", maker(4).b, action(5), row[1][0].a, chooser(1)(6), both[1](7));
    return 0;
}
