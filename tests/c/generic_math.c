// <tgmath.h>: the function depends on the types of the arguments.
#include <stdio.h>
#ifdef __clang__ // its own header does not work with the headers of Windows
#include "../../include/tgmath.h"
#else
#include <tgmath.h>
#endif
#define KIND(x) (sizeof(x) == 4 ? 'f' : 'd')
int main(void) {
    float f = 0.3f, g = 2; double d = 0.3; long double l = 0.3L; int i = 2, q; short s = 3;
    printf("%.9f %.17f %.17f %.17f\n", (double)sin(f), sin(d), (double)sin(l), sin(i));
    printf("%c%c%c%c\n", KIND(sin(f)), KIND(sin(d)), KIND(sin(i)), KIND(sqrt(s)));
    printf("%.9f %.17f %.17f %.17f\n", (double)pow(f, g), pow(f, d), pow(f, i), pow(i, s));
    printf("%c%c%c%c\n", KIND(pow(f, g)), KIND(pow(f, d)), KIND(pow(f, i)), KIND(pow(i, i)));
    printf("%.9f %c %c %.3f\n", (double)fma(f, f, f), KIND(fma(f, f, f)), KIND(fma(f, f, 1)), (double)ldexp(f, 3));
    printf("%ld %lld %d %g\n", lround(2.5f), llrint(d), ilogb(f), (double)remquo(f, g, &q));
    printf("%.9f %.9f %.9f\n", (double)sqrt(fabs(-f)), (double)exp(log(f)), (double)atan2(f, f));
    double (*plain)(double) = sin; printf("%.5f\n", plain(1));
    return 0;
}
