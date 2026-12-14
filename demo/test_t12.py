"""Exercise the pinned library definitions and sampled counterexamples outside the BFS count."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

import verify_tlc as oracle


class T12Test(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = oracle.find_moon_tla_bin()

    def test_library_definitions(self):
        # SANY loads the pinned TLA+ files via TLA-Library. The native CLI
        # receives only this module, so it must use its built-in extensions.
        source = r"""---- MODULE FoldReference ----
EXTENDS SequencesExt
VARIABLE n
Pair(a,b) == <<a,b>>
Pass(op(_,_), f(_), s) == MapThenFoldSet(op, 0, f, Max, s)
Init == n = 0
Next == n' = (n+1) % 5
Good ==
  LET s == 1..n
      seq == <<3,1,3>>
      Double(i) == i*2
  IN /\ FoldSet(Pair,0,{3,1,2}) = <<1,<<2,<<3,0>>>>>>
     /\ FoldSet(Pair,0,{{1,2},{3}}) = <<{3},<<{1,2},0>>>>
     /\ FoldSet(Pair,0,{<<1,2>>,<<3>>}) = <<<<3>>,<<<<1,2>>,0>>>>
     /\ FoldFunction(Pair,0,seq) = <<3,<<1,<<3,0>>>>>>
     /\ FoldFunctionOnSet(+,0,seq,{1,3}) = 6
     /\ Pass(Pair, LAMBDA a: a+n, {1,3}) = <<3+n,<<1+n,0>>>>
     /\ MapThenFoldSet(+,0,Double,Min,s) = n*(n+1)
     /\ kSubset(2,s) = {t \in SUBSET s: Cardinality(t)=2}
     /\ Quantify(s,LAMBDA i: i>1) = Cardinality(s \ {1})
     /\ FoldLeft(Pair,0,seq) = <<<<<<0,3>>,1>>,3>>
     /\ FoldRight(Pair,seq,0) = FoldSeq(Pair,0,seq)
     /\ SelectInSubSeq(seq,2,3,LAMBDA i: i=3) = 3
     /\ ReplaceAt(seq,4,n) = seq
     /\ Remove(seq,3) = <<1>>
     /\ SetToSeqs({}) = {<<>>}
     /\ Cardinality(SetToSeqs({1,2,3})) = 6
     /\ ReduceSet(Pair,s,17) = FoldSet(Pair,17,s)
     /\ MapThenSumSet(LAMBDA i: n,s) = n*n
     /\ FlattenSet({s,{2,3}}) = s \cup {2,3}
     /\ (n<=3 => InsertAt(seq,n+1,8) = SubSeq(seq,1,n) \o <<8>> \o SubSeq(seq,n+1,3))
     /\ RemoveAt(seq,n) = SubSeq(seq,1,n-1) \o SubSeq(seq,n+1,3)
     /\ ReplaceAll(seq,3,n) = <<n,1,n>>
     /\ SelectLastInSeq(seq,LAMBDA i:i=3) = 3
     /\ SelectLastInSubSeq(seq,1,2,LAMBDA i:i=3) = 1
     /\ Suffixes(seq) = {<<>>,<<3>>,<<1,3>>,seq}
     /\ SubSeqs(seq) = {<<>>,<<3>>,<<1>>,<<3,1>>,<<1,3>>,seq}
     /\ TupleOf({},n-1) = (IF n<=1 THEN {<<>>} ELSE {})
     /\ AntiFunction(seq)[3] = 1
     /\ Inverse(seq,{2,3},{1,2,3}) = <<2,2,3>>
     /\ Injection(s,1..2) = {f \in [s -> 1..2]: IsInjective(f)}
     /\ Surjection(s,1..2) = {f \in [s -> 1..2]: Range(f)=1..2}
     /\ Bijection(s,1..2) = Injection(s,1..2) \cap Surjection(s,1..2)
     /\ ExistsInjection(s,1..2) = (n<=2)
     /\ ExistsSurjection(s,1..2) = (n>=2)
     /\ ExistsBijection(s,1..2) = (n=2)
====
"""
        with tempfile.TemporaryDirectory() as tmp:
            tla = Path(tmp) / "FoldReference.tla"
            cfg = tla.with_suffix(".cfg")
            tla.write_text(source, encoding="utf-8")
            cfg.write_text("INIT Init\nNEXT Next\nINVARIANT Good\n", encoding="utf-8")
            java, _ = oracle.run_java_tlc(oracle.ensure_tlc_jar(None), tla, cfg)
            moon, _ = oracle.run_moon_tla(self.binary, tla, cfg)
            self.assertEqual(java["verdict"], "OK")
            self.assertEqual(oracle.normalize_moon_verdict(moon), "OK")
            for key in ("distinct_states", "states_generated", "diameter"):
                self.assertEqual(moon[key], java[key])
            self.assertEqual(moon["distinct_states"], 5)

    def test_large_two_phase(self):
        spec = oracle.SPECS_DIR / "TwoPhaseBuggy.tla"
        cfg = spec.with_name("TwoPhaseBuggyLarge.cfg")

        def run(*args, code):
            proc = subprocess.run([self.binary, *args, "--format", "json"],
                                  capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(proc.returncode, code, proc.stdout + proc.stderr)
            return json.loads(proc.stdout)

        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "trace.itf.json"
            args = ("simulate", spec, "--cfg", cfg, "--traces", "50", "--depth", "64",
                    "--seed", "42", "--coverage", "--itf-out", path)
            sample = run(*args, code=1)
            trace = path.read_bytes()
            self.assertEqual(sample, run(*args, code=1))
            self.assertEqual(trace, path.read_bytes())
            self.assertEqual(sample["status"], ["InvariantViolation", "TCConsistent"])
            self.assertEqual(sample["diagnosis"]["kind"], "two_phase_early_commit")
            self.assertEqual((sample["traces_run"], sample["transitions"]), (1, 17))
            self.assertEqual(len(sample["trace"]), 18)
            self.assertEqual(sum(row["hits"] for row in sample["coverage"]["actions"]), 18)
            # Check that every transition is legal, then require the original
            # invariant to fail precisely on the last state of that same path.
            legal = Path(tmp) / "legal.cfg"
            legal.write_text(cfg.read_text(encoding="utf-8").replace(" TCConsistent", ""),
                             encoding="utf-8")
            replay = ("replay", spec, "--trace", path, "--cfg")
            self.assertTrue(run(*replay, legal, code=0)["valid"])
            failure = run(*replay, cfg, code=1)["failure"]
            self.assertEqual(failure["step"], 17)
            self.assertEqual(failure["reason"], "INVARIANT TCConsistent is false")


if __name__ == "__main__":
    unittest.main()
