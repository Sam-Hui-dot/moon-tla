///|
/// Render a TLC-compatible plain-text diagnostic report for terminal output.
pub fn render_result_text(
  result : CheckResult,
  sampled~ : Bool = false,
) -> String {
  let sb = StringBuilder()
  sb.write_string("Module: \{result.module_name}\n")
  sb.write_string("Status: \{result.status_text}\n")
  if sampled {
    sb.write_string(
      "Stats:  distinct_states=\{result.distinct_states}, sampled_states=\{result.states_generated}, longest_depth=\{result.diameter-1}, transitions=\{result.transitions}\n",
    )
  } else {
    sb.write_string(
      "Stats:  distinct_states=\{result.distinct_states}, states_generated=\{result.states_generated}, diameter=\{result.diameter}, transitions=\{result.transitions}\n",
    )
  }
  if !result.invariants_checked.is_empty() {
    let invs = result.invariants_checked.join(", ")
    sb.write_string("Invariants: \{invs}\n")
  }
  if !result.properties_checked.is_empty() {
    let props = result.properties_checked.join(", ")
    sb.write_string("Properties: \{props}\n")
  }
  if !result.trace.is_empty() {
    let title = if result.status == Ok {
      "Sampled Trace"
    } else {
      "Counterexample Trace"
    }
    sb.write_string("\n\{title} (\{result.trace.length()} states):\n")
    for step in result.trace {
      sb.write_string("State \{step.step}: <\{step.action}>\n")
      for b in step.bindings {
        sb.write_string("  /\\ \{b.name} = \{b.value}\n")
      }
      if !step.diffs.is_empty() {
        sb.write_string("  [diff] ")
        for i = 0; i < step.diffs.length(); i = i + 1 {
          if i > 0 {
            sb.write_string("; ")
          }
          let d = step.diffs[i]
          sb.write_string("\{d.name}: \{d.before} -> \{d.after}")
        }
        sb.write_char('\n')
      }
    }
    match result.lasso_loop_start {
      Some(ls) => sb.write_string("Back to State \{ls} (infinite cycle)\n")
      None => ()
    }
  }
  if result.coverage is Some(coverage) {
    append_coverage(sb, coverage, false)
  }
  sb.to_string()
}

///|
/// Render a GitHub-flavored Markdown report summarizing model-checking stats and any counterexample trace.
pub fn render_result_markdown(
  result : CheckResult,
  sampled~ : Bool = false,
) -> String {
  let sb = StringBuilder()
  sb.write_string("# moon-tla Report: `\{result.module_name}`\n\n")
  sb.write_string("- **Status**: \{result.status_text}\n")
  sb.write_string("- **Distinct States**: `\{result.distinct_states}`\n")
  if sampled {
    sb.write_string("- **Sampled States**: `\{result.states_generated}`\n")
    sb.write_string("- **Longest Depth**: `\{result.diameter-1}`\n")
  } else {
    sb.write_string("- **States Generated**: `\{result.states_generated}`\n")
    sb.write_string("- **Graph Diameter**: `\{result.diameter}`\n")
  }
  sb.write_string("- **Transitions**: `\{result.transitions}`\n")
  if !result.invariants_checked.is_empty() {
    let invs = result.invariants_checked.join(", ")
    sb.write_string("- **Invariants**: `\{invs}`\n")
  }
  if !result.properties_checked.is_empty() {
    let props = result.properties_checked.join(", ")
    sb.write_string("- **Properties**: `\{props}`\n")
  }
  if result.blocked_endpoint() is Some(d) {
    sb.write_string("\n## Blocked actions at state \{d.step}\n\n")
    for item in d.blocked_actions {
      sb.write_string("    " + item.explanation() + "\n")
    }
  }
  if !result.trace.is_empty() {
    sb.write_string(
      if result.status == Ok {
        "\n## Sampled Trace\n\n"
      } else {
        "\n## Counterexample Trace\n\n"
      },
    )
    sb.write_string("| Step | Action | Changed Variables | Full State |\n")
    sb.write_string("| ---: | --- | --- | --- |\n")
    for step in result.trace {
      let diff_sb = StringBuilder()
      if step.step == 1 {
        diff_sb.write_string("*(initial)*")
      } else if step.diffs.is_empty() {
        diff_sb.write_string("*(stutter)*")
      } else {
        for i = 0; i < step.diffs.length(); i = i + 1 {
          if i > 0 {
            diff_sb.write_string("; ")
          }
          let d = step.diffs[i]
          diff_sb.write_string("`\{d.name}`: `\{d.before}` -> `\{d.after}`")
        }
      }
      let state_sb = StringBuilder()
      for i = 0; i < step.bindings.length(); i = i + 1 {
        if i > 0 {
          state_sb.write_string(", ")
        }
        let b = step.bindings[i]
        state_sb.write_string("`\{b.name}=\{b.value}`")
      }
      sb.write_string(
        "| \{step.step} | `\{step.action}` | \{diff_sb.to_string()} | \{state_sb.to_string()} |\n",
      )
    }
    match result.lasso_loop_start {
      Some(ls) =>
        sb.write_string("\n> Lasso cycle returns to **State \{ls}**.\n")
      None => ()
    }
  }
  if result.coverage is Some(coverage) {
    append_coverage(sb, coverage, true)
  }
  sb.to_string()
}

///|
fn append_coverage(
  sb : StringBuilder,
  coverage : ActionCoverage,
  markdown : Bool,
) -> Unit {
  sb.write_string(
    if markdown {
      "\n## Action Coverage\n\n"
    } else {
      "\nAction Coverage\n"
    },
  )
  if !coverage.complete {
    sb.write_string("Partial exploration. Zero hits are inconclusive.\n\n")
  }
  let sep = if markdown { " | " } else { "\t" }
  let border = if markdown { "| " } else { "" }
  let end = if markdown { " |" } else { "" }
  fn line(values : Array[String]) -> Unit {
    sb.write_string(border + values.join(sep) + end + "\n")
  }
  let mapped = coverage.actions.any(row => row.source is Some(_))
  let header = [
    "Phase", "Branch", "Action", "Hits", "Generated", "Distinct", "% generated",
    "% distinct", "Status",
  ]
  let rule = [
    "---", "---:", "---", "---:", "---:", "---:", "---:", "---:", "---",
  ]
  if mapped {
    header.push("PlusCal source")
    rule.push("---")
  }
  line(header)
  if markdown {
    line(rule)
  }
  for row in coverage.actions {
    let status = if row.dead {
      "DEAD"
    } else if row.hits == 0 {
      "0 hits"
    } else {
      ""
    }
    let cells = [
      row.phase,
      row.branch.to_string(),
      row.action,
      row.hits.to_string(),
      row.generated.to_string(),
      row.distinct.to_string(),
      coverage_percent(row.generated_share),
      coverage_percent(row.distinct_share),
      status,
    ]
    if mapped {
      cells.push(
        match row.source {
          None => ""
          Some(loc) => {
            let routine = match loc.procedure {
              Some(name) => " / \{name}"
              None => ""
            }
            "\{loc.process}\{routine} / \{loc.label} (L\{loc.start_line}-\{loc.end_line})"
          }
        },
      )
    }
    line(cells)
  }
}

///|
fn coverage_percent(share : Double) -> String {
  let tenths = (share * 1000.0 + 0.5).to_int()
  "\{tenths / 10}.\{tenths % 10}%"
}
