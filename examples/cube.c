/* A spinning, shaded 3D cube drawn with text.

   arccc cube.c -o cube.exe
   clang cube.c -o cube.exe

   cube [FRAMES]    FRAMES defaults to 900, about 30 seconds; 0 runs until Ctrl+C. */
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define WIDTH 78
#define HEIGHT 36
#define STEPS 64            /* points along each edge of a face */
#define DISTANCE 4.2        /* from the eye to the centre of the cube */
#define ZOOM 62.0
#define FRAMES_PER_SECOND 30

typedef struct { double x, y, z; } Vec;

/* Each face is its outward normal and the two directions that span it. */
static const struct { Vec normal, u, v; } faces[6] = {
    {{ 0,  0,  1}, {1, 0, 0}, {0, 1, 0}}, {{ 0,  0, -1}, {1, 0, 0}, {0, 1, 0}},
    {{ 1,  0,  0}, {0, 1, 0}, {0, 0, 1}}, {{-1,  0,  0}, {0, 1, 0}, {0, 0, 1}},
    {{ 0,  1,  0}, {1, 0, 0}, {0, 0, 1}}, {{ 0, -1,  0}, {1, 0, 0}, {0, 0, 1}},
};
static const char shades[] = ".,-~:;=!*%$"; /* from dark to bright */
static const Vec light = {-0.48, 0.64, -0.60};

static char screen[HEIGHT][WIDTH + 1];
static double nearest[HEIGHT][WIDTH]; /* 1 / depth of what each cell shows; 0 if it is empty */
static volatile sig_atomic_t stopped;

static void stop(int number) { (void)number; stopped = 1; }

static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

static Vec rotate(Vec p, double a, double b, double c) {
    Vec q;
    q.x = p.x; q.y = p.y * cos(a) - p.z * sin(a); q.z = p.y * sin(a) + p.z * cos(a);
    p = q;
    q.x = p.x * cos(b) + p.z * sin(b); q.z = p.z * cos(b) - p.x * sin(b);
    p = q;
    q.x = p.x * cos(c) - p.y * sin(c); q.y = p.x * sin(c) + p.y * cos(c);
    return q;
}

static void plot(Vec p, int edge, char ch) {
    double near = 1 / (p.z + DISTANCE);
    int column = (int)floor(WIDTH / 2.0 + ZOOM * p.x * near + 0.5);
    int row = (int)floor(HEIGHT / 2.0 - ZOOM / 2 * p.y * near + 0.5); /* cells are twice as tall as wide */
    if (column < 0 || column >= WIDTH || row < 0 || row >= HEIGHT || near <= nearest[row][column]) return;
    nearest[row][column] = edge ? near * 1.03 : near; /* faces must not hide their own edges */
    screen[row][column] = ch;
}

static void draw(double a, double b, double c) {
    int f, i, j;
    memset(nearest, 0, sizeof nearest);
    for (i = 0; i < HEIGHT; i++) {
        memset(screen[i], ' ', WIDTH);
        screen[i][WIDTH] = '\n';
    }
    for (f = 0; f < 6; f++) {
        Vec n = rotate(faces[f].normal, a, b, c), u = rotate(faces[f].u, a, b, c), v = rotate(faces[f].v, a, b, c);
        double bright = dot(n, light);
        int shade = (int)((bright + 1) / 2 * (sizeof shades - 2) + 0.5);
        Vec eye;
        eye.x = n.x; eye.y = n.y; eye.z = n.z + DISTANCE;
        if (dot(n, eye) >= 0) continue; /* it faces away */
        for (i = 0; i <= STEPS; i++) for (j = 0; j <= STEPS; j++) {
            double s = 2.0 * i / STEPS - 1, t = 2.0 * j / STEPS - 1;
            int edge = i < 2 || i > STEPS - 2 || j < 2 || j > STEPS - 2;
            Vec p;
            p.x = n.x + s * u.x + t * v.x;
            p.y = n.y + s * u.y + t * v.y;
            p.z = n.z + s * u.z + t * v.z;
            plot(p, edge, edge ? '#' : shades[shade]);
        }
    }
}

int main(int argc, char **argv) {
    long frames = argc > 1 ? atol(argv[1]) : 900, n;
    clock_t next = clock();
    signal(SIGINT, stop);
    system("");                   /* makes the Windows console understand the codes below */
    printf("\x1b[2J\x1b[?25l");   /* clear the screen and hide the cursor */
    for (n = 0; !stopped && (!frames || n < frames); n++) {
        draw(n * 0.031, n * 0.047, n * 0.019);
        printf("\x1b[H");         /* back to the top left */
        fwrite(screen, 1, sizeof screen, stdout);
        fflush(stdout);
        next += CLOCKS_PER_SEC / FRAMES_PER_SECOND;
        while (!stopped && clock() < next) {}
    }
    printf("\x1b[?25h");
    return 0;
}
