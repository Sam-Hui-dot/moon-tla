///|
/// A finite ITF trace or a lasso whose last state returns to the zero-based loop index.
pub(all) struct ItfTrace {
  vars : Array[String]
  states : Array[Array[TlaVal]]
  params : Array[(String, TlaVal)]
  loop_start : Int32?
  meta : Map[String, Json]
  state_meta : Array[Map[String, Json]]
}

///|
fn itf_error(path : String, message : String) -> TlaError {
  InvalidInput("ITF \{path}: \{message}")
}

///|
fn itf_object(value : Json, path : String) -> Map[String, Json] raise TlaError {
  guard value is Object(fields) else {
    raise itf_error(path, "expected object")
  }
  fields
}

///|
fn itf_array(value : Json, path : String) -> Array[Json] raise TlaError {
  guard value is Array(items) else { raise itf_error(path, "expected array") }
  items
}

///|
fn itf_required(
  fields : Map[String, Json],
  name : String,
  path : String,
) -> Json raise TlaError {
  guard fields.get(name) is Some(value) else {
    raise itf_error(path, "missing field '\{name}'")
  }
  value
}

///|
fn itf_meta(
  fields : Map[String, Json],
  path : String,
) -> Map[String, Json] raise TlaError {
  match fields.get("#meta") {
    Some(value) => itf_object(value, path + "/#meta")
    None => Map([])
  }
}

///|
fn itf_integer(raw : String, path : String) -> Int64 raise TlaError {
  let digits = if raw.has_prefix("-") { raw[1:] } else { raw[:] }
  guard !digits.is_empty() && digits.iter().all(c => c >= '0' && c <= '9') else {
    raise itf_error(path, "expected decimal integer")
  }
  @string.parse_int64(raw) catch {
    _ =>
      raise itf_error(
        path, "integer outside the signed 64-bit TLA+ runtime range",
      )
  }
}

///|
fn itf_path(parent : String, part : String) -> String {
  parent +
  "/" +
  part.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
}

///|
fn decode_itf_value(
  value : Json,
  path : String,
  model_paths : Set[String],
) -> TlaVal raise TlaError {
  fn items(values : Array[Json]) -> Array[TlaVal] raise TlaError {
    let decoded = []
    for i, item in values {
      decoded.push(decode_itf_value(item, "\{path}/\{i}", model_paths))
    }
    decoded
  }
  match value {
    True => Bool(true)
    False => Bool(false)
    String(s) => if model_paths.contains(path) { ModelVal(s) } else { Str(s) }
    Array(values) => Tuple(items(values))
    Object(fields) => {
      if fields.length() == 1 {
        match fields.get("#bigint") {
          Some(String(raw)) => return Int(itf_integer(raw, path))
          Some(_) => raise itf_error(path, "#bigint must be a decimal string")
          None => ()
        }
        if fields.get("#set") is Some(values) {
          return normalize_set(items(itf_array(values, path + "/#set")))
        }
        if fields.get("#tup") is Some(values) {
          return Tuple(items(itf_array(values, path + "/#tup")))
        }
        if fields.get("#map") is Some(values) {
          let entries = []
          let keys : Set[TlaVal] = Set([])
          for i, pair in itf_array(values, path + "/#map") {
            guard pair is Array([key, item]) else {
              raise itf_error(
                "\{path}/\{i}",
                "#map entry must contain exactly two values",
              )
            }
            let key = decode_itf_value(key, "\{path}/\{i}/0", model_paths)
            guard !keys.contains(key) else {
              raise itf_error(path, "duplicate #map key")
            }
            keys.insert(key)
            entries.push(
              (key, decode_itf_value(item, "\{path}/\{i}/1", model_paths)),
            )
          }
          return make_func(entries)
        }
      }
      let entries = []
      for name, field in fields {
        guard !name.has_prefix("#") else {
          raise itf_error(
            path,
            "unsupported or malformed tagged value '\{name}'",
          )
        }
        entries.push(
          (
            TlaVal::Str(name),
            decode_itf_value(field, itf_path(path, name), model_paths),
          ),
        )
      }
      make_func(entries)
    }
    _ => raise itf_error(path, "expected ITF value (integers use #bigint)")
  }
}

///|
fn encode_itf_value(
  value : TlaVal,
  path : String,
  model_paths : Array[Json],
) -> Json {
  fn items(values : Array[TlaVal]) -> Json {
    let encoded = []
    for i, item in values {
      encoded.push(encode_itf_value(item, "\{path}/\{i}", model_paths))
    }
    Json::array(encoded)
  }
  match value {
    Bool(v) => @json.ToJson::to_json(v)
    Str(v) => @json.ToJson::to_json(v)
    ModelVal(v) => {
      model_paths.push(@json.ToJson::to_json(path))
      @json.ToJson::to_json(v)
    }
    Int(n) => Json::object({ "#bigint": @json.ToJson::to_json(n.to_string()) })
    Set(values) => Json::object({ "#set": items(values) })
    Tuple(values) => Json::object({ "#tup": items(values) })
    Func(values) => {
      let entries = []
      for i, (key, item) in values {
        entries.push(
          Json::array([
            encode_itf_value(key, "\{path}/\{i}/0", model_paths),
            encode_itf_value(item, "\{path}/\{i}/1", model_paths),
          ]),
        )
      }
      Json::object({ "#map": Json::array(entries) })
    }
  }
}

///|
fn read_itf_names(
  items : Array[Json],
  seen : Set[String],
  path : String,
) -> Array[String] raise TlaError {
  let names = []
  for item in items {
    guard item is String(name) && !name.is_empty() && name != "#meta" else {
      raise itf_error(path, "expected nonempty state field name")
    }
    guard !seen.contains(name) else {
      raise itf_error(path, "duplicate name '\{name}'")
    }
    seen.insert(name)
    names.push(name)
  }
  names
}

///|
/// Read standard ITF data and preserve producer metadata. Runtime TLA+ integers
/// are signed 64-bit. Out-of-range values are rejected before replay.
pub fn parse_trace_itf_json(source : String) -> ItfTrace raise TlaError {
  let json = @json.parse(
    source,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    err => raise InvalidInput("invalid ITF JSON: \{err}")
  }
  let fields = itf_object(json, "/")
  let seen : Set[String] = Set([])
  let vars = read_itf_names(
    itf_array(itf_required(fields, "vars", "/"), "/vars"),
    seen,
    "/vars",
  )
  let param_names = match fields.get("params") {
    Some(items) => read_itf_names(itf_array(items, "/params"), seen, "/params")
    None => []
  }
  let rows = itf_array(itf_required(fields, "states", "/"), "/states")
  let loop_start = match fields.get("loop") {
    None | Some(Null) => None
    Some(Number(_, repr=Some(raw))) => {
      let index = itf_integer(raw, "/loop")
      guard index >= 0L && index < rows.length().to_int64() else {
        raise itf_error("/loop", "loop index is outside states")
      }
      Some(index.to_int())
    }
    Some(_) => raise itf_error("/loop", "expected zero-based integer")
  }
  if rows.is_empty() && !param_names.is_empty() {
    raise itf_error("/params", "requires an initial state")
  }
  let params = []
  let states = []
  let state_meta = []
  for i, row in rows {
    let path = "/states/\{i}"
    let state = itf_object(row, path)
    let metadata = itf_meta(state, path)
    let model_paths : Set[String] = Set([])
    if metadata.get("moon-tla.modelValues") is Some(values) {
      for item in itf_array(values, path + "/#meta/moon-tla.modelValues") {
        guard item is String(location) else {
          raise itf_error(path, "model value path must be a string")
        }
        model_paths.insert(location)
      }
    }
    for name in state.keys() {
      guard name == "#meta" || seen.contains(name) else {
        raise itf_error(path, "undeclared field '\{name}'")
      }
    }
    for j, name in param_names {
      if i == 0 || state.contains(name) {
        let value = decode_itf_value(
          itf_required(state, name, path),
          itf_path("", name),
          model_paths,
        ) catch {
          err => raise itf_error(path, error_message(err))
        }
        if i == 0 {
          params.push((name, value))
        } else if params[j].1 != value {
          raise itf_error(path, "parameter '\{name}' changed")
        }
      }
    }
    let values = []
    for name in vars {
      values.push(
        decode_itf_value(
          itf_required(state, name, path),
          itf_path("", name),
          model_paths,
        ) catch {
          err => raise itf_error(path, error_message(err))
        },
      )
    }
    states.push(values)
    state_meta.push(metadata)
  }
  { vars, states, params, loop_start, meta: itf_meta(fields, "/"), state_meta, }
}

///|
/// Encode an ITF trace. TLC model values use strings with per-state metadata
/// recording their locations, including when the same spelling is also a string.
pub fn render_trace_itf_json(trace : ItfTrace) -> String {
  let fields : Map[String, Json] = {
    "#meta": Json::object(trace.meta),
    "vars": @json.ToJson::to_json(trace.vars),
  }
  if !trace.params.is_empty() {
    fields["params"] = @json.ToJson::to_json(trace.params.map(pair => pair.0))
  }
  if trace.loop_start is Some(index) {
    fields["loop"] = @json.ToJson::to_json(index)
  }
  let rows = []
  for i, values in trace.states {
    let row : Map[String, Json] = Map([])
    let model_paths = []
    if i == 0 {
      for (name, value) in trace.params {
        row[name] = encode_itf_value(value, itf_path("", name), model_paths)
      }
    }
    for j, name in trace.vars {
      row[name] = encode_itf_value(values[j], itf_path("", name), model_paths)
    }
    let metadata = match trace.state_meta.get(i) {
      Some(meta) => meta.copy()
      None => Map([])
    }
    metadata.remove("moon-tla.modelValues")
    if !model_paths.is_empty() {
      metadata["moon-tla.modelValues"] = Json::array(model_paths)
    }
    row["#meta"] = Json::object(metadata)
    rows.push(Json::object(row))
  }
  fields["states"] = Json::array(rows)
  Json::object(fields).stringify()
}

///|
fn export_itf_steps(
  module_name : String,
  vars : Array[String],
  steps : Array[TraceStep],
  loop_start : Int32?,
) -> String {
  // The checker repeats the anchor as a final display row. ITF records its
  // incoming transition implicitly via the loop index.
  let count = steps.length() - (if loop_start is Some(_) { 1 } else { 0 })
  let states = []
  let state_meta = []
  for i in 0..<count {
    states.push(steps[i].values)
    state_meta.push({
      "index": @json.ToJson::to_json(i),
      "action": @json.ToJson::to_json(steps[i].action),
    })
  }
  let meta : Map[String, Json] = {
    "source": @json.ToJson::to_json(module_name),
    "description": @json.ToJson::to_json("Generated by moon-tla"),
  }
  if loop_start is Some(_) && steps.last() is Some(last) {
    meta["moon-tla.loopAction"] = @json.ToJson::to_json(last.action)
  }
  render_trace_itf_json({
    vars,
    states,
    params: [],
    loop_start: loop_start.map(index => index - 1),
    meta,
    state_meta,
  })
}

///|
/// Export raw counterexample values, including when an ALIAS changes the display.
pub fn export_trace_itf_json(result : CheckResult) -> String {
  export_itf_steps(
    result.module_name,
    result.variables,
    result.trace,
    result.lasso_loop_start,
  )
}

///|
pub fn Simulation::trace_itf_json(self : Simulation) -> String raise TlaError {
  guard self.position() >= 0 else {
    raise InvalidInput("select an initial state before exporting a trace")
  }
  let steps = build_trace(
    self.names,
    i => self.history[i].1,
    Array::makei(self.position() + 1, i => (i, self.history[i].0)),
  )
  export_itf_steps(self.module_name, self.names, steps, None)
}
