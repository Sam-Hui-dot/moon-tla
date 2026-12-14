///|
// moonrun filesystem ABI for Wasm GC. Paths use UTF-16 and file data UTF-8.
#external
priv type Handle

///|
fn new_path() -> Handle = "__moonbit_fs_unstable" "begin_create_string"

///|
fn path_unit(h : Handle, unit : UInt16) -> Unit = "__moonbit_fs_unstable" "string_append_char"

///|
fn finish_path(h : Handle) -> Handle = "__moonbit_fs_unstable" "finish_create_string"

///|
fn exists(h : Handle) -> Bool = "__moonbit_fs_unstable" "path_exists"

///|
fn read_file(h : Handle) -> Int32 = "__moonbit_fs_unstable" "read_file_to_bytes_new"

///|
fn content_handle() -> Handle = "__moonbit_fs_unstable" "get_file_content"

///|
fn open_bytes(h : Handle) -> Handle = "__moonbit_fs_unstable" "begin_read_byte_array"

///|
fn read_byte(h : Handle) -> Int32 = "__moonbit_fs_unstable" "byte_array_read_byte"

///|
fn close_bytes(h : Handle) -> Unit = "__moonbit_fs_unstable" "finish_read_byte_array"

///|
fn new_bytes() -> Handle = "__moonbit_fs_unstable" "begin_create_byte_array"

///|
fn append_byte(h : Handle, b : Int32) -> Unit = "__moonbit_fs_unstable" "byte_array_append_byte"

///|
fn finish_bytes(h : Handle) -> Handle = "__moonbit_fs_unstable" "finish_create_byte_array"

///|
fn write_file(path : Handle, content : Handle) -> Int32 = "__moonbit_fs_unstable" "write_bytes_to_file_new"

///|
fn host_path(path : String) -> Handle {
  let h = new_path()
  for unit in path.code_units() {
    path_unit(h, unit)
  }
  finish_path(h)
}

///|
fn host_exists(path : String) -> Bool {
  exists(host_path(path))
}

///|
fn host_read(path : String) -> String raise {
  guard read_file(host_path(path)) != -1 else {
    raise @moon-tla.TlaError::InvalidInput("cannot read \{path}")
  }
  let h = open_bytes(content_handle())
  defer close_bytes(h)
  let data = []
  while true {
    let b = read_byte(h)
    if b < 0 {
      break
    }
    data.push(b.to_byte())
  }
  @utf8.decode_lossy(Bytes::from_array(data))
}

///|
fn host_write(path : String, content : String) -> Unit raise {
  let h = new_bytes()
  for b in @utf8.encode(content) {
    append_byte(h, b.to_int())
  }
  guard write_file(host_path(path), finish_bytes(h)) != -1 else {
    raise @moon-tla.TlaError::InvalidInput("cannot write \{path}")
  }
}
