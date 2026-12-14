///|
extern "js" fn node_read(path : String) -> String? =
  #| path => {
  #|   try { return process.getBuiltinModule("fs").readFileSync(path, "utf8"); }
  #|   catch { return undefined; }
  #| }

///|
extern "js" fn node_write(path : String, content : String) -> Bool =
  #| (path, content) => {
  #|   try { process.getBuiltinModule("fs").writeFileSync(path, content); return true; }
  #|   catch { return false; }
  #| }

///|
extern "js" fn host_exists(path : String) -> Bool =
  #| path => process.getBuiltinModule("fs").existsSync(path)

///|
fn host_read(path : String) -> String raise {
  guard node_read(path) is Some(text) else {
    raise @moon-tla.TlaError::InvalidInput("cannot read \{path}")
  }
  text
}

///|
fn host_write(path : String, content : String) -> Unit raise {
  guard node_write(path, content) else {
    raise @moon-tla.TlaError::InvalidInput("cannot write \{path}")
  }
}
