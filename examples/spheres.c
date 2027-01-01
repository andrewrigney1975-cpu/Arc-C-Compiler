/* Ray traces a pyramid of spheres on a grey floor, lit by two soft spotlights.

   arccc spheres.c -o spheres.exe
   clang spheres.c -o spheres.exe

   spheres [-t] [WIDTH] [SAMPLES] [FILE.bmp]
     -t        draws in the terminal with 24-bit colour instead of writing a file
     WIDTH     in pixels, 1920 by default (100 with -t); the height is 9/16 of that
     SAMPLES   squared is the number of points per pixel; 3 by default

   Red grows along x, blue along y, and green along z, which points up. So do reflection and
   highlights: the bottom layer is matt and the top sphere a mirror. Transparency grows along y,
   and light bends as it passes through, with the refractive index below. Each sphere is solved
   from its equation, so there are no polygons.

   The camera has a lens focused on the top sphere. Red, green and blue are traced separately:
   the lens focuses and magnifies them differently, and the spheres bend blue the most. The program avoids library functions whose last
   digit varies, so every correct compiler gives the same image. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define LAYERS 4
#define SPHERES (LAYERS * (LAYERS + 1) * (2 * LAYERS + 1) / 6)
#define INDEX 1.667       /* of refraction, for green */
#define DISPERSION 0.022 /* how much that differs for red and blue */
#define APERTURE 0.27    /* the radius of the lens */
#define FRINGE 0.0035    /* how much larger the lens shows blue than green, and green than red */
#define DEFOCUS 0.012    /* how much further away it focuses red than green, and green than blue */
#define MOST_SAMPLES 32
#define BOUNCES 10
#define FAINT 0.01       /* light that adds less than this is not followed */
#define SHADOW_RAYS 12   /* for each light, where its shadow is soft */
#define FAR_AWAY 1e30
#define TINY 1e-6

typedef struct { double x, y, z; } Vec;
typedef struct { Vec centre, colour, tint, through; double reflect, clear, shine; int gloss; } Sphere; /* through: the light it lets past */
typedef struct { Vec at, aim, colour, across, up; double size, inner, outer; } Light; /* inner, outer: cosines of the cone */

static Sphere spheres[SPHERES];
static Light lights[2] = {
    {{ 1.5, -12.0, 12.0}, {0, 0, 1.5}, {250, 186, 124}, {0, 0, 0}, {0, 0, 0}, 1.1, 0.940, 0.850}, /* orange */
    {{12.5,  4.0, 10.0}, {0, 0, 1.5}, {140, 245, 268}, {0, 0, 0}, {0, 0, 0}, 1.1, 0.940, 0.850}, /* cyan */
};
static Vec disc[SHADOW_RAYS]; /* points spread evenly over a disc of radius 1, in x and y */
static Vec lens[MOST_SAMPLES * MOST_SAMPLES]; /* the same for the lens */
static double refraction;     /* the index for the colour being traced */
static Vec middle;            /* a ball around all spheres, to skip most of the work */
static double reach;

static Vec vec(double x, double y, double z) { Vec v; v.x = x; v.y = y; v.z = z; return v; }
static Vec add(Vec a, Vec b) { return vec(a.x + b.x, a.y + b.y, a.z + b.z); }
static Vec sub(Vec a, Vec b) { return vec(a.x - b.x, a.y - b.y, a.z - b.z); }
static Vec scale(Vec a, double s) { return vec(a.x * s, a.y * s, a.z * s); }
static Vec times(Vec a, Vec b) { return vec(a.x * b.x, a.y * b.y, a.z * b.z); }
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static Vec cross(Vec a, Vec b) { return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
static Vec unit(Vec a) { return scale(a, 1 / sqrt(dot(a, a))); }

static unsigned long long seed = 1;
static double chance(void) { /* from 0 up to 1 */
    seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
    return (double)(seed >> 33) / 2147483648.0;
}

static double power(double x, int n) {
    double r = 1;
    for (; n; n >>= 1, x *= x) if (n & 1) r *= x;
    return r;
}

/* Spreads points evenly over a disc, each turned by the golden angle from the one before. */
static void spread(Vec *points, int count) {
    const double turn_x = -0.73736887807831963, turn_y = 0.67549029426152364;
    double x = 1, y = 0;
    int i;
    for (i = 0; i < count; i++) {
        double r = sqrt((i + 0.5) / count), t = x * turn_x - y * turn_y;
        points[i] = vec(r * x, r * y, 0);
        y = x * turn_y + y * turn_x;
        x = t;
    }
}

/* A random turn: *x and *y become its cosine and sine, times size. */
static void turn(double size, double *x, double *y) {
    double r;
    do { *x = 2 * chance() - 1; *y = 2 * chance() - 1; r = *x * *x + *y * *y; } while (r > 1 || r < 0.01);
    r = size / sqrt(r);
    *x *= r;
    *y *= r;
}

static void build(int points) {
    /* Each layer rests in the gaps of the one below. The radius is 1. */
    const double rise = sqrt(2.0), half = LAYERS - 1;
    int layer, i, j, n = 0;
    for (layer = 0; layer < LAYERS; layer++) for (i = 0; i < LAYERS - layer; i++) for (j = 0; j < LAYERS - layer; j++) {
        Sphere *s = &spheres[n++];
        double high = (double)layer / (LAYERS - 1);
        s->centre = vec(2 * i - (LAYERS - 1 - layer), 2 * j - (LAYERS - 1 - layer), 1 + layer * rise);
        s->colour = vec(0.04 + 0.92 * (s->centre.x + half) / (2 * half), 0.04 + 0.92 * high, 0.04 + 0.92 * (s->centre.y + half) / (2 * half));
        s->reflect = high;
        s->clear = 0.96 * (s->centre.y + half) / (2 * half);
        s->tint = add(scale(s->colour, 0.3), vec(0.7, 0.7, 0.7)); /* at each crossing of the surface */
        s->through = scale(times(s->tint, s->tint), (1 - s->reflect) * s->clear * 0.9);
        s->shine = high * 1.4;
        s->gloss = 8 << 2 * layer;
    }
    middle = vec(0, 0, 1 + half * rise / 3);
    for (i = 0; i < SPHERES; i++) {
        Vec d = sub(spheres[i].centre, middle);
        double r = sqrt(dot(d, d)) + 1.001;
        if (r > reach) reach = r;
    }
    spread(disc, SHADOW_RAYS);
    spread(lens, points);
    for (i = 0; i < 2; i++) {
        Vec d = unit(sub(lights[i].aim, lights[i].at));
        lights[i].across = unit(cross(d, vec(0, 0, 1)));
        lights[i].up = cross(lights[i].across, d);
        lights[i].aim = d; /* from here on a direction */
    }
}

/* Does the ray, whose direction has length 1, meet the ball around the spheres? */
static int near_pyramid(Vec from, Vec dir) {
    Vec d = sub(middle, from);
    double along = dot(d, dir), gap = dot(d, d) - reach * reach;
    return gap < 0 || (along > 0 && along * along > gap);
}

/* The first sphere that the ray meets, or -1. *t becomes the distance. */
static int hit(Vec from, Vec dir, double *t) {
    int i, found = -1;
    if (!near_pyramid(from, dir)) return -1;
    for (i = 0; i < SPHERES; i++) {
        /* |from + t dir - centre| = 1 */
        Vec d = sub(spheres[i].centre, from);
        double along = dot(d, dir), under = along * along - dot(d, d) + 1, near;
        if (along <= 0 || under <= 0) continue;
        near = along - sqrt(under);
        if (near > TINY && near < *t) { *t = near; found = i; }
    }
    return found;
}

/* How much of a light gets past the spheres. Clear ones tint it, but do not focus it. */
static Vec passes(Vec from, Vec dir, double most) {
    Vec light = vec(1, 1, 1);
    int i;
    if (!near_pyramid(from, dir)) return light;
    for (i = 0; i < SPHERES; i++) {
        Vec d = sub(spheres[i].centre, from);
        double along = dot(d, dir), under = along * along - dot(d, d) + 1;
        if (along > 0 && under > 0) {
            double near = along - sqrt(under);
            if (near <= TINY || near >= most) continue;
            light = times(light, spheres[i].through);
            if (light.x + light.y + light.z < FAINT) return vec(0, 0, 0);
        }
    }
    return light;
}

/* The light that reaches point p, whose normal is n, as diffuse light and as highlights. */
static void shade(Vec p, Vec n, Vec dir, int gloss, Vec *diffuse, Vec *highlight) {
    int i, j;
    *diffuse = *highlight = vec(0, 0, 0);
    for (i = 0; i < 2; i++) {
        const Light *l = &lights[i];
        Vec to = sub(l->at, p), way = unit(to), half;
        double cone = -dot(way, l->aim), facing = dot(n, way), x, y, r, strength;
        Vec open = vec(0, 0, 0), first = open;
        if (cone <= l->outer || facing <= 0) continue;
        cone = cone >= l->inner ? 1 : (cone - l->outer) / (l->inner - l->outer);
        cone = cone * cone * (3 - 2 * cone); /* a soft edge */
        /* A random turn of the disc for every point turns bands in the shadow into fine noise. */
        turn(l->size, &x, &y);
        for (j = 0; j < SHADOW_RAYS; j++) {
            const Vec *at = &disc[j * 5 % SHADOW_RAYS]; /* so that the first few are spread out too */
            double a = at->x * x - at->y * y, b = at->x * y + at->y * x, far;
            Vec ray = add(to, add(scale(l->across, a), scale(l->up, b)));
            far = sqrt(dot(ray, ray));
            ray = passes(p, scale(ray, 1 / far), far);
            open = add(open, ray);
            if (!j) first = ray;
            else if (ray.x != first.x || ray.y != first.y) first.x = -1;
            if (j == 3 && first.x >= 0) { open = scale(first, SHADOW_RAYS); break; } /* all agree: no edge here */
        }
        open = times(open, l->colour);
        strength = cone / dot(to, to) / SHADOW_RAYS;
        *diffuse = add(*diffuse, scale(open, strength * facing));
        half = unit(sub(way, dir));
        r = dot(n, half);
        if (r > 0) *highlight = add(*highlight, scale(open, strength * power(r, gloss)));
    }
}

static double most(Vec a) { double m = a.x > a.y ? a.x : a.y; return m > a.z ? m : a.z; }

/* Splits light arriving along dir at a surface with normal n into a reflected and a refracted part.
   eta is the refractive index of this side divided by that of the other. Returns the part that is
   reflected, by Fresnel's equations, and sets *bent to the direction of the rest. */
static double split(Vec dir, Vec n, double eta, Vec *bent) {
    double in = -dot(dir, n), k = 1 - eta * eta * (1 - in * in), out, s, p;
    *bent = dir;
    if (k <= 0) return 1; /* total reflection */
    out = sqrt(k);
    *bent = unit(add(scale(dir, eta), scale(n, eta * in - out)));
    s = (eta * in - out) / (eta * in + out);
    p = (eta * out - in) / (eta * out + in);
    return (s * s + p * p) / 2;
}

/* The light that comes along a ray from outside the spheres or, with inside >= 0, from within
   that one. weight is how much of it will reach the eye. */
static Vec trace(Vec from, Vec dir, int inside, Vec weight, int bounce) {
    Vec total = vec(0, 0, 0), diffuse, highlight, p, n, bent, mirrored, part;
    double t = FAR_AWAY, glass, reflected;
    const Sphere *s;
    int i;
    if (bounce > BOUNCES || most(weight) < FAINT) return total;
    if (inside >= 0) { /* straight to the other side */
        s = &spheres[inside];
        t = 2 * dot(sub(s->centre, from), dir);
        n = unit(sub(s->centre, add(from, scale(dir, t)))); /* points inwards */
        p = sub(s->centre, n);
        glass = split(dir, n, refraction, &bent);
        part = scale(s->tint, 1 - glass);
        total = times(part, trace(p, bent, -1, times(weight, part), bounce + 1));
        mirrored = sub(dir, scale(n, 2 * dot(n, dir)));
        return add(total, scale(trace(p, mirrored, inside, scale(weight, glass), bounce + 1), glass));
    }
    if (dir.z < 0) t = -from.z / dir.z; /* the floor is z = 0 */
    i = hit(from, dir, &t);
    if (i < 0 && dir.z >= 0) { /* a dim sky, a little lighter near the horizon */
        double low = 1 - dir.z;
        return add(vec(0.010, 0.013, 0.022), scale(vec(0.050, 0.056, 0.070), low * low * low));
    }
    p = add(from, scale(dir, t));
    if (i < 0) {
        double fade = 1 / (1 + dot(p, p) * 0.0025);
        Vec sky = scale(vec(0.060, 0.069, 0.092), 1 - fade); /* the far floor blends into the sky */
        p.z = 0;
        shade(p, vec(0, 0, 1), dir, 1, &diffuse, &highlight);
        return add(scale(add(diffuse, vec(0.035, 0.037, 0.042)), 0.5 * fade), sky);
    }
    s = &spheres[i];
    n = unit(sub(p, s->centre));
    p = add(s->centre, n);
    shade(p, n, dir, s->gloss, &diffuse, &highlight);
    diffuse = times(add(diffuse, scale(vec(0.040, 0.043, 0.050), 1 + 0.5 * n.z)), s->colour);
    total = add(scale(diffuse, (1 - s->reflect) * (1 - s->clear)), scale(highlight, s->shine));
    /* What is not reflected like a mirror is matt or clear, and clear surfaces reflect a little too. */
    glass = (1 - s->reflect) * s->clear;
    reflected = split(dir, n, 1 / refraction, &bent);
    part = scale(s->tint, glass * (1 - reflected));
    reflected = s->reflect + glass * reflected;
    total = add(total, times(part, trace(p, bent, i, times(weight, part), bounce + 1)));
    mirrored = sub(dir, scale(n, 2 * dot(n, dir)));
    return add(total, scale(trace(p, mirrored, -1, scale(weight, reflected), bounce + 1), reflected));
}

static int level(double v) { /* keeps bright light from clipping, and corrects for the screen */
    int n;
    v = v * (1 + v / 9) / (1 + v);
    n = (int)(sqrt(v) * 255 + 0.5);
    return n > 255 ? 255 : n;
}

static void put(unsigned char *p, unsigned long v) { int i; for (i = 0; i < 4; i++) p[i] = (unsigned char)(v >> 8 * i); }

static int save(const char *name, const unsigned char *pixels, int width, int height) {
    static const unsigned char none[4];
    unsigned char head[54] = {'B', 'M'};
    int pad = -(width * 3) & 3, y, bad;
    FILE *f = fopen(name, "wb");
    if (!f) { perror(name); return 1; }
    put(head + 2, 54 + (unsigned long)(width * 3 + pad) * height);
    put(head + 10, 54);
    put(head + 14, 40);
    put(head + 18, width);
    put(head + 22, height);
    head[26] = 1;
    head[28] = 24;
    fwrite(head, 1, sizeof head, f);
    for (y = height; y-- > 0;) { /* from the bottom row up */
        fwrite(pixels + 3 * (size_t)width * y, 3, width, f);
        fwrite(none, 1, pad, f);
    }
    bad = ferror(f);
    if (fclose(f) || bad) { perror(name); return 1; }
    return 0;
}

/* Every character is two pixels: the upper half of the cell has the text colour. */
static void show(const unsigned char *p, int width, int height) {
    int x, y;
    system("chcp 65001 >nul"); /* UTF-8; running any command also turns on colour codes in the Windows console */
    for (y = 0; y + 1 < height; y += 2) {
        for (x = 0; x < width; x++) {
            const unsigned char *a = p + 3 * (y * width + x), *b = a + 3 * width;
            printf("\x1b[38;2;%d;%d;%dm\x1b[48;2;%d;%d;%dm\xe2\x96\x80", a[2], a[1], a[0], b[2], b[1], b[0]);
        }
        printf("\x1b[0m\n");
    }
}

int main(int argc, char **argv) {
    const Vec eye = vec(13.2, -8.2, 6.6), target = vec(0, 0, 2.35);
    const char *name = "spheres.bmp";
    int text = 0, width = 0, samples = 3, height, x, y, i, j, k, c, numbers = 0, bad = 0;
    unsigned char *pixels;
    Vec ahead, right, up;
    double focus;
    clock_t start = clock();
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-t")) text = 1;
        else if (argv[i][0] >= '0' && argv[i][0] <= '9' && numbers < 2) { if (numbers++) samples = atoi(argv[i]); else width = atoi(argv[i]); }
        else name = argv[i];
    }
    if (!width) width = text ? 100 : 1920;
    if (width < 8 || width > 8000 || samples < 1 || samples > MOST_SAMPLES) { fprintf(stderr, "usage: spheres [-t] [WIDTH] [SAMPLES] [FILE.bmp]\n"); return 2; }
    height = width * 9 / 16;
    pixels = malloc((size_t)width * height * 3);
    if (!pixels) { fprintf(stderr, "out of memory\n"); return 1; }
    build(samples * samples);
    ahead = unit(sub(target, eye));
    right = unit(cross(ahead, vec(0, 0, 1)));
    up = cross(right, ahead);
    focus = dot(sub(spheres[SPHERES - 1].centre, eye), ahead); /* the top sphere is the last one */
    for (y = 0; y < height; y++) {
        for (x = 0; x < width; x++) {
            double sum[3] = {0, 0, 0}, lens_x, lens_y;
            unsigned char *p = pixels + 3 * ((size_t)y * width + x);
            turn(APERTURE, &lens_x, &lens_y);
            for (j = 0; j < samples; j++) for (k = 0; k < samples; k++) {
                const Vec *at = &lens[(j * samples + k) * 7 % (samples * samples)];
                double u = (x + (k + chance()) / samples - width / 2.0) / width * 1.06, v = (height / 2.0 - y - (j + chance()) / samples) / width * 1.06;
                double a = at->x * lens_x - at->y * lens_y, b = at->x * lens_y + at->y * lens_x;
                Vec offset = add(scale(right, a), scale(up, b));
                unsigned long long same = seed;
                for (c = 0; c < 3; c++) { /* red, green, blue */
                    double shift = 1 - (c - 1) * FRINGE;
                    Vec sharp = scale(add(ahead, add(scale(right, u * shift), scale(up, v * shift))), focus * (1 - (c - 1) * DEFOCUS)), light;
                    seed = same; /* so that the noise has no colour */
                    refraction = INDEX + (c - 1) * DISPERSION;
                    light = trace(add(eye, offset), unit(sub(sharp, offset)), -1, vec(c == 0, c == 1, c == 2), 0);
                    sum[c] += c == 0 ? light.x : c == 1 ? light.y : light.z;
                }
            }
            p[0] = (unsigned char)level(sum[2] / (samples * samples));
            p[1] = (unsigned char)level(sum[1] / (samples * samples));
            p[2] = (unsigned char)level(sum[0] / (samples * samples));
        }
        if (!text && y % 8 == 0) { fprintf(stderr, "\r%d%%", 100 * y / height); fflush(stderr); }
    }
    if (text) show(pixels, width, height);
    else {
        bad = save(name, pixels, width, height);
        if (!bad) fprintf(stderr, "\r%s: %d x %d pixels in %.1f s\n", name, width, height, (double)(clock() - start) / CLOCKS_PER_SEC);
    }
    free(pixels);
    return bad;
}
