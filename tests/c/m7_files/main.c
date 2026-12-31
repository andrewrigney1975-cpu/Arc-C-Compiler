#include "shapes.h"
#include "shapes.h"
#include "sub/once.h"
#include "sub/once.h"
#define HEADER <stdio.h>
#include HEADER
#define LOCAL "sub/values.h"
int values[] = {
#include LOCAL
};
int main(void) {
    struct shape s = {3, 4};
    printf("%d %d %d %d\n", area(&s), values[2], (int)(sizeof values / sizeof *values), once);
    return helper(LIMIT);
}
