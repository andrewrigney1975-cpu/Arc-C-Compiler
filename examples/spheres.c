/* Ray traces a pyramid of spheres on a grey floor, lit by two round spotlights and a light bar.

   arccc spheres.c -o spheres.exe
   clang spheres.c -o spheres.exe

   spheres [-t] [WIDTH[xHEIGHT]] [SAMPLES] [FILE.bmp]
     -t        draws in the terminal with 24-bit colour instead of writing a file
     WIDTH     in pixels, 3840 by default (100 with -t); without HEIGHT it is 9/16 of that
     SAMPLES   squared is the least number of points per pixel; 2 by default. Pixels that are
               still noisy get up to 6 times as many

   Red grows along x, blue along y, and green along z, which points up. So do reflection and
   highlights: the bottom layer is matt and the top sphere a mirror. Transparency grows along y,
   and light bends as it passes through, with the refractive index below. Each sphere is solved
   from its equation, so there are no polygons.

   Only spheres that are not clear at all have bumps. These grow from none on the red sphere in front
   to the strongest on the dark one at the back left. They come from Gaussian noise, which tilts the
   normals. The lights have an area, so shadows are soft, and the lights show in the picture, in
   reflections and through glass.

   The camera has a lens focused on the top sphere. Red, green and blue are traced separately:
   the lens focuses and magnifies them differently, and the spheres bend blue the most. It also
   bulges the picture a little, like a fisheye. The program avoids library functions whose last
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
#define FISHEYE 0.32     /* how much the lens shrinks the edges of the picture */
#define FLOOR_MIRROR 0.5 /* the part of the light that the floor reflects at the flattest angles; from straight above, none */
#define GLARE 3.5        /* the most that one point can add to a pixel; 3 shows as full brightness */
#define MOST_SAMPLES 32
#define ROUNDS 6         /* of SAMPLES squared points, for pixels that need them */
#define NOISE 0.006      /* in brightness on the screen, from 0 to 1, that is good enough */
#define BOUNCES 10
#define FAINT 0.01       /* light that adds less than this is not followed */
#define SHADOW_RAYS 12   /* for each spotlight, where its shadow is soft */
#define BAR_RAYS 8       /* for the light bar */
#define BUMPS 0.13       /* how far the strongest bumps tilt the surface */
#define GRAIN 7.0        /* bumps per unit of length */
#define GRID 32          /* the noise repeats after this many bumps; a power of 2 */
#define FAR_AWAY 1e30
#define TINY 1e-6

typedef struct { double x, y, z; } Vec;
typedef struct { Vec centre, colour, tint, through; double reflect, clear, shine, bumps; int gloss; } Sphere; /* through: the light it lets past */
typedef struct {
    Vec at, aim, colour;  /* aim: what it faces. colour: its strength, as if it all came from one point */
    double width, height; /* half the size of a bar, or the radius of a disc twice */
    double inner, outer;  /* cosines of a spotlight's cone. Bars shine evenly to all sides in front */
    int bar;
    Vec across, up;
} Light;

static Sphere spheres[SPHERES];
#define LIGHTS 3
static Light lights[LIGHTS] = {
    {{ 1.5, -12.0, 12.0}, {0, 0, 1.5}, {225, 167, 112}, 1.1, 1.1, 0.940, 0.850, 0, {0, 0, 0}, {0, 0, 0}}, /* orange */
    {{12.5,  4.0, 10.0}, {0, 0, 1.5}, {126, 220, 240}, 1.1, 1.1, 0.940, 0.850, 0, {0, 0, 0}, {0, 0, 0}}, /* cyan */
    {{ 0.0,  0.0,  7.5}, {0.509, -0.318, 6.7}, {13, 12.6, 12}, 3.2, 0.13, 0, 0, 1, {0, 0, 0}, {0, 0, 0}}, /* the bar, tilted towards the camera */
};
static Vec disc[SHADOW_RAYS]; /* points spread evenly over a disc of radius 1, in x and y */
static Vec lens[MOST_SAMPLES * MOST_SAMPLES * ROUNDS]; /* the same for the lens */
static double noise_at[GRID][GRID][GRID];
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
        s->shine = 3 * high * (1 - high); /* a mirror shows the lights themselves instead */
        s->bumps = s->clear > 0 ? 0 : BUMPS * (half - s->centre.x) / (2 * half);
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
    for (i = 0; i < GRID; i++) for (j = 0; j < GRID; j++) for (n = 0; n < GRID; n++) {
        double sum = -6; /* twelve even random numbers make one that is very nearly Gaussian */
        for (layer = 0; layer < 12; layer++) sum += chance();
        noise_at[i][j][n] = sum;
    }
    for (i = 0; i < LIGHTS; i++) {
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

/* Smooth noise at p. Returns the direction in which it rises. */
static Vec slope(Vec p) {
    double at[3], f[3], g[3], rise[3] = {0, 0, 0};
    int cell[3], i, corner;
    at[0] = p.x; at[1] = p.y; at[2] = p.z;
    for (i = 0; i < 3; i++) {
        double whole = floor(at[i]), t = at[i] - whole;
        cell[i] = (int)whole;
        f[i] = t * t * t * (t * (t * 6 - 15) + 10);  /* from 0 to 1, flat at both ends */
        g[i] = 30 * t * t * (t * (t - 2) + 1);       /* how fast that changes */
    }
    for (corner = 0; corner < 8; corner++) {
        int a = corner & 1, b = corner >> 1 & 1, c = corner >> 2;
        double v = noise_at[(cell[0] + a) & (GRID - 1)][(cell[1] + b) & (GRID - 1)][(cell[2] + c) & (GRID - 1)];
        double x = a ? f[0] : 1 - f[0], y = b ? f[1] : 1 - f[1], z = c ? f[2] : 1 - f[2];
        rise[0] += v * (a ? g[0] : -g[0]) * y * z;
        rise[1] += v * (b ? g[1] : -g[1]) * x * z;
        rise[2] += v * (c ? g[2] : -g[2]) * x * y;
    }
    return vec(rise[0], rise[1], rise[2]);
}

/* The normal of sphere s where its true one is n, for a ray along dir that arrives from outside. */
static Vec bumpy(const Sphere *s, Vec n, Vec dir) {
    Vec at, rise, tilted;
    if (s->bumps <= 0) return n;
    at = add(scale(add(n, scale(s->centre, 1.7)), GRAIN), vec(100, 100, 100));
    rise = add(slope(at), scale(slope(scale(at, 2.13)), 0.5)); /* and finer, lower ones */
    rise = sub(rise, scale(n, dot(rise, n)));
    tilted = unit(sub(n, scale(rise, s->bumps)));
    return dot(tilted, dir) < -0.02 ? tilted : n;
}

/* Bumps may send a ray to the wrong side of the surface. This turns it back. */
static Vec keep(Vec dir, Vec side) { double d = dot(dir, side); return d > 0 ? dir : sub(dir, scale(side, 2 * d)); }

/* How strongly light l shines in a direction; cosine is that of the angle to straight ahead. */
static double beam(const Light *l, double cosine) {
    double v;
    if (cosine <= l->outer) return 0;
    if (l->bar) return cosine;
    v = cosine >= l->inner ? 1 : (cosine - l->outer) / (l->inner - l->outer);
    return v * v * (3 - 2 * v); /* a soft edge */
}

/* Finds a light in front of everything closer than *t. Returns its brightness, or 0. */
static Vec lamp(Vec from, Vec dir, double *t) {
    Vec seen = vec(0, 0, 0);
    int i;
    for (i = 0; i < LIGHTS; i++) {
        const Light *l = &lights[i];
        double facing = -dot(dir, l->aim), far, a, b;
        Vec d = sub(l->at, from);
        if (facing <= 0) continue;
        far = -dot(d, l->aim) / facing;
        if (far <= TINY || far >= *t) continue;
        d = sub(scale(dir, far), d); /* from the middle of the light */
        a = dot(d, l->across) / l->width;
        b = dot(d, l->up) / l->height;
        if (l->bar ? a * a > 1 || b * b > 1 : a * a + b * b > 1) continue;
        *t = far;
        seen = scale(l->colour, (l->bar ? 1 : beam(l, facing)) / (l->width * l->height * (l->bar ? 4 : 3.14159265358979)));
        seen = add(seen, vec(0.02, 0.02, 0.02)); /* so that a spotlight is not black from the side */
    }
    return seen;
}

/* The light that reaches point p, as diffuse light and as highlights. n is the normal, and
   true_n the one without bumps. */
static void shade(Vec p, Vec n, Vec true_n, Vec dir, int gloss, Vec *diffuse, Vec *highlight) {
    int i, j;
    *diffuse = *highlight = vec(0, 0, 0);
    for (i = 0; i < LIGHTS; i++) {
        const Light *l = &lights[i];
        Vec middle_way = sub(l->at, p), first = vec(0, 0, 0), matt = first, shiny = first;
        int rays = l->bar ? BAR_RAYS : SHADOW_RAYS, same = 1;
        double x = 0, y = 0;
        if (!l->bar) {
            if (dot(middle_way, true_n) <= -l->width || beam(l, -dot(unit(middle_way), l->aim)) <= 0) continue;
            /* A random turn of the disc for every point turns bands in the shadow into fine noise. */
            turn(l->width, &x, &y);
        } else if (dot(middle_way, l->aim) >= 0) continue;
        else { x = chance(); y = chance(); }
        for (j = 0; j < rays; j++) {
            double a, b, far, facing, strength, r;
            Vec way, open;
            if (l->bar) {
                double t = j * 0.618033988749895 + y;
                a = l->width * (2 * (j + x) / rays - 1);
                b = l->height * (2 * (t - floor(t)) - 1);
            } else {
                const Vec *at = &disc[j * 5 % SHADOW_RAYS]; /* so that the first few are spread out too */
                a = at->x * x - at->y * y;
                b = at->x * y + at->y * x;
            }
            way = add(middle_way, add(scale(l->across, a), scale(l->up, b)));
            far = sqrt(dot(way, way));
            way = scale(way, 1 / far);
            facing = dot(n, way);
            open = facing > 0 && dot(true_n, way) > 0 ? passes(p, way, far) : vec(0, 0, 0);
            if (!j) first = open;
            else if (open.x != first.x || open.y != first.y) same = 0;
            strength = beam(l, -dot(way, l->aim)) / (far * far);
            matt = add(matt, scale(open, strength * facing));
            r = dot(n, unit(sub(way, dir)));
            if (r > 0) shiny = add(shiny, scale(open, strength * power(r, gloss)));
            if (j == 3 && same && !l->bar) { rays = 4; break; } /* all agree: no edge of a shadow here */
        }
        *diffuse = add(*diffuse, times(l->colour, scale(matt, 1.0 / rays)));
        *highlight = add(*highlight, times(l->colour, scale(shiny, 1.0 / rays)));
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
    Vec total = vec(0, 0, 0), diffuse, highlight, p, n, true_n, bent, mirrored, part;
    double t = FAR_AWAY, glass, reflected;
    const Sphere *s;
    int i;
    if (bounce > BOUNCES || most(weight) < FAINT) return total;
    if (inside >= 0) { /* straight to the other side */
        s = &spheres[inside];
        t = 2 * dot(sub(s->centre, from), dir);
        true_n = unit(sub(s->centre, add(from, scale(dir, t)))); /* points inwards */
        p = sub(s->centre, true_n);
        n = scale(bumpy(s, scale(true_n, -1), scale(dir, -1)), -1);
        glass = split(dir, n, refraction, &bent);
        part = scale(s->tint, 1 - glass);
        total = times(part, trace(p, keep(bent, scale(true_n, -1)), -1, times(weight, part), bounce + 1));
        mirrored = keep(sub(dir, scale(n, 2 * dot(n, dir))), true_n);
        return add(total, scale(trace(p, mirrored, inside, scale(weight, glass), bounce + 1), glass));
    }
    if (dir.z < 0) t = -from.z / dir.z; /* the floor is z = 0 */
    i = hit(from, dir, &t);
    part = lamp(from, dir, &t);
    if (part.x > 0) return part;
    if (i < 0 && dir.z >= 0) { /* a dim sky, a little lighter near the horizon */
        double low = 1 - dir.z;
        return add(vec(0.010, 0.013, 0.022), scale(vec(0.050, 0.056, 0.070), low * low * low));
    }
    p = add(from, scale(dir, t));
    if (i < 0) {
        double fade = 1 / (1 + dot(p, p) * 0.0025), mirror = (1 + dir.z) * FLOOR_MIRROR * fade; /* more at flatter angles */
        Vec sky = scale(vec(0.060, 0.069, 0.092), 1 - fade); /* the far floor blends into the sky */
        p.z = 0;
        shade(p, vec(0, 0, 1), vec(0, 0, 1), dir, 1, &diffuse, &highlight);
        total = add(scale(add(diffuse, vec(0.035, 0.037, 0.042)), 0.5 * fade * (1 - mirror)), sky);
        return add(total, scale(trace(p, vec(dir.x, dir.y, -dir.z), -1, scale(weight, mirror), bounce + 1), mirror));
    }
    s = &spheres[i];
    true_n = unit(sub(p, s->centre));
    p = add(s->centre, true_n);
    n = bumpy(s, true_n, dir);
    shade(p, n, true_n, dir, s->gloss, &diffuse, &highlight);
    diffuse = times(add(diffuse, scale(vec(0.040, 0.043, 0.050), 1 + 0.5 * n.z)), s->colour);
    total = add(scale(diffuse, (1 - s->reflect) * (1 - s->clear)), scale(highlight, s->shine));
    /* What is not reflected like a mirror is matt or clear, and clear surfaces reflect a little too. */
    glass = (1 - s->reflect) * s->clear;
    reflected = split(dir, n, 1 / refraction, &bent);
    part = scale(s->tint, glass * (1 - reflected));
    reflected = s->reflect + glass * reflected;
    total = add(total, times(part, trace(p, keep(bent, scale(true_n, -1)), i, times(weight, part), bounce + 1)));
    mirrored = keep(sub(dir, scale(n, 2 * dot(n, dir))), true_n);
    return add(total, scale(trace(p, mirrored, -1, scale(weight, reflected), bounce + 1), reflected));
}

/* From 0 to 1, at most half a pixel further than the pixel at either side: points near its middle
   count most, and neighbours share the points between them. */
static double tent(double even) {
    double v = 2 * even - 1;
    return 0.5 + (v < 0 ? sqrt(1 + v) - 1 : 1 - sqrt(1 - v));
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
    const Vec eye = vec(14.0, -8.75, 6.9), target = vec(0, 0, 3.05);
    const char *name = "spheres.bmp";
    int text = 0, width = 0, samples = 2, height = 0, x, y, i, j, k, c, numbers = 0, bad = 0, batch, count, stride, round;
    unsigned char *pixels;
    double *above; /* the brightness of the last WIDTH pixels */
    Vec ahead, right, up;
    double focus, points = 0;
    clock_t start = clock();
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-t")) text = 1;
        else if (argv[i][0] >= '0' && argv[i][0] <= '9' && numbers < 2) { if (numbers++) samples = atoi(argv[i]); else { const char *by = strchr(argv[i], 'x'); width = atoi(argv[i]); if (by) height = atoi(by + 1); } }
        else name = argv[i];
    }
    if (!width) width = text ? 100 : 3840;
    if (!height) height = width * 9 / 16;
    if (width < 8 || height < 2 || height > 8000 || width > 8000 || samples < 1 || samples > MOST_SAMPLES) { fprintf(stderr, "usage: spheres [-t] [WIDTH[xHEIGHT]] [SAMPLES] [FILE.bmp]\n"); return 2; }
    pixels = malloc((size_t)width * height * 3);
    above = calloc(width, sizeof *above);
    if (!pixels || !above) { fprintf(stderr, "out of memory\n"); return 1; }
    batch = samples * samples;
    count = batch * ROUNDS;
    stride = count % 7 ? 7 : count % 11 ? 11 : 13; /* visits every point of the lens once, in mixed order */
    build(count);
    ahead = unit(sub(target, eye));
    right = unit(cross(ahead, vec(0, 0, 1)));
    up = cross(right, ahead);
    focus = dot(sub(spheres[SPHERES - 1].centre, eye), ahead); /* the top sphere is the last one */
    for (y = 0; y < height; y++) {
        for (x = 0; x < width; x++) {
            double sum[3] = {0, 0, 0}, squares = 0, lens_x, lens_y, mean = 0, noise, edge, good;
            unsigned char *p = pixels + 3 * ((size_t)y * width + x);
            int n = 0;
            turn(APERTURE, &lens_x, &lens_y);
            for (round = 0; round < ROUNDS; round++) {
                for (j = 0; j < samples; j++) for (k = 0; k < samples; k++) {
                    const Vec *at = &lens[n * stride % count];
                    double u = (x + tent((k + chance()) / samples) - width / 2.0) / width * 1.06;
                    double v = (height / 2.0 - y - tent((j + chance()) / samples)) / width * 1.06;
                    double a = at->x * lens_x - at->y * lens_y, b = at->x * lens_y + at->y * lens_x, bulge = 1 + FISHEYE * (u * u + v * v), all = 0;
                    Vec offset = add(scale(right, a), scale(up, b));
                    unsigned long long same = seed;
                    for (c = 0; c < 3; c++) { /* red, green, blue */
                        double shift = bulge * (1 - (c - 1) * FRINGE), seen;
                        Vec sharp = scale(add(ahead, add(scale(right, u * shift), scale(up, v * shift))), focus * (1 - (c - 1) * DEFOCUS)), light;
                        seed = same; /* so that the noise has no colour */
                        refraction = INDEX + (c - 1) * DISPERSION;
                        light = trace(add(eye, offset), unit(sub(sharp, offset)), -1, vec(c == 0, c == 1, c == 2), 0);
                        seen = c == 0 ? light.x : c == 1 ? light.y : light.z;
                        if (seen > GLARE) seen = GLARE; /* or single points that hit a light would leave specks */
                        sum[c] += seen;
                        all += seen / 3;
                    }
                    squares += all * all;
                    n++;
                }
                /* The error of the mean so far, as it would show on the screen: its curve is about a square root. */
                mean = (sum[0] + sum[1] + sum[2]) / (3 * n);
                noise = n > 1 ? (squares / n - mean * mean) / (n - 1) : 1;
                good = 4 * NOISE * NOISE * (mean + 0.002);
                /* The first points can agree by chance, so near an edge they are not trusted. */
                edge = fabs(mean - above[x]);
                if (x && fabs(mean - above[x - 1]) > edge) edge = fabs(mean - above[x - 1]);
                if (noise < good && (round || edge * edge < 9 * good)) break;
            }
            above[x] = mean;
            points += n;
            p[0] = (unsigned char)level(sum[2] / n);
            p[1] = (unsigned char)level(sum[1] / n);
            p[2] = (unsigned char)level(sum[0] / n);
        }
        if (!text && y % 8 == 0) { fprintf(stderr, "\r%d%%", 100 * y / height); fflush(stderr); }
    }
    if (text) show(pixels, width, height);
    else {
        bad = save(name, pixels, width, height);
        if (!bad) fprintf(stderr, "\r%s: %d x %d pixels, %.1f points each, in %.1f s\n", name, width, height, points / width / height, (double)(clock() - start) / CLOCKS_PER_SEC);
    }
    free(pixels);
    free(above);
    return bad;
}
