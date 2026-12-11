///|
async test "CLI rejects an unknown parse output format" {
  let result = Ok(run(["parse", "demo/specs/DieHard.tla", "--format", "yaml"])) catch {
    @moon-tla.TlaError::InvalidInput(message) => Err(message)
    err => raise err
  }
  assert_eq(result, Err("unsupported --format: yaml"))
}

///|
async test "CLI rejects extra arguments to eval" {
  let result = Ok(run(["eval", "TRUE", "FALSE"])) catch {
    @moon-tla.TlaError::InvalidInput(message) => Err(message)
    err => raise err
  }
  assert_eq(result, Err(usage))
}

///|
test "CLI detects a missing value before the next flag" {
  let result = Ok(next_flag_value(["--out", "--exit-zero"], 0, "--out")) catch {
    @moon-tla.TlaError::InvalidInput(message) => Err(message)
    err => raise err
  }
  assert_eq(result, Err("--out requires a value"))
}

///|
async test "CLI rejects negative search limits" {
  for flag in ["--max-states", "--max-graph-nodes"] {
    let result = Ok(
      run(["check", "demo/specs/DieHard.tla", flag, "-1", "--no-deadlock"]),
    ) catch {
      @moon-tla.TlaError::InvalidInput(message) => Err(message)
      err => raise err
    }
    assert_eq(result, Err("\{flag} must be nonnegative"))
  }
}
