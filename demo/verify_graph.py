"""Canonical state and edge comparison for native JSON and TLC's DOT export."""

import json
import re

from verify_pcal import tlc_graph


TOKENS = re.compile(r'\s*("(?:\\.|[^"\\])*"|<<|>>|\|->|:>|@@|\.\.|-?\d+|[A-Za-z_]\w*|[{}\[\](),])')
BINDING = re.compile(r"(?m)^(?:/\\ )?([A-Za-z_]\w*) = ")


def value_key(source):
    """Parse only the concrete TLA+ values emitted by the two checkers."""
    source = source.strip()
    tokens = []
    offset = 0
    while offset < len(source):
        match = TOKENS.match(source, offset)
        if not match:
            raise ValueError(f"Unsupported value display: {source!r} at offset {offset}")
        tokens.append(match[1])
        offset = match.end()
    tokens.append(None)
    offset = 0

    def take(expected=None):
        nonlocal offset
        token = tokens[offset]
        if token is None or (expected is not None and expected != token):
            raise ValueError(f"Expected {expected or 'a value'} in {source!r}, got {token!r}")
        offset += 1
        return token

    def elements(close, element, separator=","):
        result = []
        if tokens[offset] != close:
            result.append(element())
            while tokens[offset] == separator:
                take(separator)
                result.append(element())
        take(close)
        return result

    def field():
        token = take()
        key = ("str", json.loads(token) if token.startswith('"') else token)
        take("|->")
        return key, value()

    def entry():
        key = value()
        take(":>")
        return key, value()

    def value():
        token = take()
        if token == "{":
            return ("set", frozenset(elements("}", value)))
        if token == "<<":
            return ("function", frozenset((("int", i), v) for i, v in enumerate(elements(">>", value), 1)))
        if token == "[":
            return ("function", frozenset(elements("]", field)))
        if token == "(":
            return ("function", frozenset(elements(")", entry, "@@")))
        if token.startswith('"'):
            return ("str", json.loads(token))
        if token.removeprefix("-").isdigit():
            lo = int(token)
            if tokens[offset] == "..":
                take("..")
                hi = int(take())
                return ("set", frozenset(("int", value) for value in range(lo, hi + 1)))
            return ("int", lo)
        if token in ("FALSE", "TRUE"):
            return ("bool", token)
        if token[0].isalpha() or token[0] == "_":
            return ("model", token)
        raise ValueError(f"Unexpected token {token!r} in {source!r}")

    result = value()
    if tokens[offset] is not None:
        raise ValueError(f"Trailing tokens in {source!r}")
    return result


def valuation(text):
    bindings = list(BINDING.finditer(text))
    if not bindings:
        raise ValueError(f"Missing assignments in {text!r}")
    return tuple(sorted(
        (match[1], value_key(text[match.end():bindings[i + 1].start() if i + 1 < len(bindings) else len(text)]))
        for i, match in enumerate(bindings)
    ))


def verify_graph(moon, dot, name):
    states = {node["id"]: valuation(node["detail"]) for node in moon["graph_nodes"]}
    assert len(states) == moon["distinct_states"], f"{name}: native graph export is incomplete"
    initial = {states[node["id"]] for node in moon["graph_nodes"] if node["is_init"]}
    edges = {(states[edge["from"]], states[edge["to"]]) for edge in moon["graph_edges"]}

    java_states, java_initial, java_edges = tlc_graph(dot, key=valuation)
    for label, actual, expected in (
        ("state valuations", set(states.values()), java_states),
        ("initial states", initial, java_initial),
        ("directed edges", edges, java_edges),
    ):
        if actual != expected:
            missing = next(iter(expected - actual), None)
            extra = next(iter(actual - expected), None)
            raise AssertionError(
                f"{name}: {label} differ, MoonBit={len(actual)}, TLC={len(expected)}\n"
                f"One TLC-only item: {missing!r}\nOne MoonBit-only item: {extra!r}"
            )
    return {"states": len(states), "initial": len(initial), "edges": len(edges)}
