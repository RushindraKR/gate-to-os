"""vcd.py -- minimal VCD reader (enough for iverilog / verilator dumps)."""


def load(path, want):
    """Return {signal_path: [(time, value_str), ...]} for signals whose full
    hierarchical name ends with one of the strings in `want`."""
    ids, scope, data = {}, [], {}
    with open(path) as f:
        it = iter(f)
        for line in it:
            tok = line.split()
            if not tok:
                continue
            if tok[0] == "$scope":
                scope.append(tok[2])
            elif tok[0] == "$upscope":
                scope.pop()
            elif tok[0] == "$var":
                code, name = tok[3], tok[4]
                full = ".".join(scope + [name])
                for w in want:
                    if full.endswith(w):
                        ids.setdefault(code, []).append(w)
                        data.setdefault(w, [])
            elif tok[0] == "$enddefinitions":
                break
        t = 0
        for line in it:
            line = line.strip()
            if not line:
                continue
            c = line[0]
            if c == "#":
                t = int(line[1:])
            elif c in "01xzXZ":
                code = line[1:]
                for w in ids.get(code, []):
                    data[w].append((t, c))
            elif c in "bB":
                parts = line[1:].split()
                if len(parts) != 2:
                    continue
                val, code = parts
                for w in ids.get(code, []):
                    data[w].append((t, val))
    return data


def value_at(changes, t):
    v = None
    for (tt, vv) in changes:
        if tt > t:
            break
        v = vv
    return v


def to_int(v):
    if v is None or any(ch in v for ch in "xXzZ"):
        return None
    return int(v, 2)
