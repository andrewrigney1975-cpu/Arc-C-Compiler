// Expands every use of a macro in program text, one work-item each.
#include "pp.h"

#define TEXT_STEPS 4096
#define TEXT_WORK 16384
#define WORDS (sizeof(Ex) / 4)

// arg: round | rounds << 16. A use that is not finished keeps its state in the
// pool and goes on in the next round.
PASS(expand, S_SEG) {
    union { Ex e; uint word[WORDS]; } s;
    uint round = arg & 0xffff, rounds = arg >> 16, from = c->seg_asm[i], saved = NONE;
    if (round) {
        if (c->seg_count[i] != NONE) return;
        saved = c->seg_head[i];
        for (uint k = 0; k < WORDS; k++) s.word[k] = c->pool[saved + k];
    } else {
        for (uint k = 0; k < WORDS; k++) s.word[k] = 0;
        s.e.unit = file_of(c->tu_asm, COUNT(c->st, S_TU), from);
        s.e.origin = c->tu_asm[s.e.unit];
        s.e.base = s.e.first = from;
        s.e.end = COUNT(c->st, S_ASM);
        s.e.text = 1;
        c->seg_err[i] = 0;
    }
    s.e.work = 0;
    for (uint step = 0; step < TEXT_STEPS && s.e.work < TEXT_WORK && !s.e.done && !s.e.err; step++) expand_step(c, &s.e);
    if (!s.e.done && !s.e.err) {
        if (saved == NONE) saved = take(c, &s.e, WORDS);
        if (!s.e.err) {
            for (uint k = 0; k < WORDS; k++) c->pool[saved + k] = s.word[k];
            c->seg_head[i] = saved;
            c->seg_count[i] = NONE;
            c->seg_stop[i] = from + 1;
            if (round + 1 == rounds) atomic_max(ATOMIC(COUNT(c->st, S_XROUND)), 2 * rounds);
            return;
        }
    }
    bool failed = s.e.err != 0;
    c->seg_head[i] = failed ? 0 : s.e.out.head;
    c->seg_count[i] = failed ? 0 : s.e.out.n;
    c->seg_stop[i] = failed ? from + 1 : s.e.base;
    c->seg_err[i] = s.e.err == E_POOL ? 0 : s.e.err;
    c->seg_etok[i] = s.e.etok;
}
