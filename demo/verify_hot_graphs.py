"""Compare complete safety graphs separately from the cold-process matrix.

TLC and moon-tla can discover different concrete members of the same orbit.
For a symmetry run enumerate the entire declared group independently here,
without using either checker's canonicalizer. Never quotient a plain graph.
"""
from itertools import permutations, product
from pathlib import Path
from tempfile import TemporaryDirectory

from benchmark_matrix import COUNTERS, matrix
from verify_graph import tlc_graph, valuation
from verify_tlc import ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict, run_java_tlc, run_moon_tla

# Domains of the paired configurations constructed by benchmark_matrix.matrix.
GROUPS = {
    "SimpleAllocator C6R1": [("c1", "c2", "c3", "c4", "c5", "c6")],
    "SimpleAllocator C6R2": [("c1", "c2", "c3", "c4", "c5", "c6"), ("r1", "r2")],
    "GermanControl N3": [("n1", "n2", "n3")],
    "FLASH N2D3": [("n1", "n2"), ("d1", "d2", "d3")],
    "ACP_SB P3": [("p0", "p1", "p2")],
}


def renamings(groups):
    for images in product(*(permutations(g) for g in groups)):
        yield {x: y for g, image in zip(groups, images) for x, y in zip(g, image)}


def rename(value, mapping):
    kind, data = value
    if kind == "model":
        return kind, mapping.get(data, data)
    if kind == "set":
        return kind, tuple(sorted(rename(v, mapping) for v in data))
    if kind == "function":
        return kind, tuple(sorted((rename(k, mapping), rename(v, mapping)) for k, v in data))
    return value


def compare(name, moon, dot, groups):
    # Intern canonical typed values as dense IDs to bound memory on large
    # edge sets. Python tuple repr here contains only strings, ints and bools.
    maps = list(renamings(groups))
    ids = {}

    def key(text):
        state = valuation(text)
        rep = min(tuple((k, rename(v, m)) for k, v in state) for m in maps)
        return ids.setdefault(repr(rep), len(ids))

    nodes = {node["id"]: key(node["detail"]) for node in moon["graph_nodes"]}
    initial = {nodes[node["id"]] for node in moon["graph_nodes"] if node["is_init"]}
    edges = {(nodes[e["from"]], nodes[e["to"]]) for e in moon["graph_edges"]}
    assert len(nodes) == len(ids) == moon["distinct_states"], name
    expected, starts, arcs = tlc_graph(dot, key=key)
    assert set(nodes.values()) == expected, (name, "states", len(ids), len(expected))
    assert initial == starts, (name, "initial", len(initial), len(starts))
    assert edges == arcs, (name, "edges", len(edges - arcs), len(arcs - edges))
    print("GRAPH_OK", name, "states", len(nodes), "initial", len(initial), "edges", len(edges))


def main():
    binary, jar = find_moon_tla_bin(), ensure_tlc_jar(None)
    checked = 0
    with TemporaryDirectory(prefix="moon-full-graphs-") as tmp:
        root = Path(tmp)
        for name, tla, configs, _ in matrix(root):
            if name not in GROUPS and name != "SimpleRegular P7":
                continue
            for mode, cfg in enumerate(configs):
                label = name + (" symmetry" if mode else " plain")
                dot = root / (cfg.stem + ".dot")
                java, _ = run_java_tlc(jar, tla, cfg, graph_path=dot)
                moon, _ = run_moon_tla(binary, tla, cfg, graph_nodes=java["distinct_states"])
                assert java["verdict"] == normalize_moon_verdict(moon) == "OK", label
                assert moon["symmetry_applied"] == bool(mode), label
                assert all(java[k] == moon[k] for k in COUNTERS), label
                compare(label, moon, dot, GROUPS[name] if mode else [])
                del moon
                checked += 1
    assert checked == 11


if __name__ == "__main__":
    main()
