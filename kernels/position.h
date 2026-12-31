// From positions in the spliced source to raw positions and lines.
// Raw position of a position in the spliced source.
static uint raw_of(constant Ctx *c, uint pos) {
    uint lo = 0, hi = COUNT(c->st, S_RCHUNK), n = COUNT(c->st, S_RAW);
    while (hi - lo > 1) {
        uint mid = (lo + hi) / 2;
        if (c->raw_first[mid] <= pos) lo = mid; else hi = mid;
    }
    uint at = c->raw_first[lo], i = lo * CHUNK;
    for (uint end = min(i + CHUNK, n); i < end; i++) {
        if (spliced_out(c->raw, n, i)) continue;
        if (at++ == pos) break;
    }
    return i;
}

// Newlines before raw position `raw`, counted from the start of all input.
static uint lines_before(constant Ctx *c, uint raw) {
    uint chunk = raw / CHUNK, n = c->raw_nl[chunk];
    for (uint i = chunk * CHUNK; i < raw; i++) n += c->raw[i] == '\n';
    return n;
}
