///|
async fn read_text(path : String) -> String {
  @fs.read_file(path).text()
}

///|
async fn write_text(path : String, content : String) -> Unit {
  @fs.write_file(path, content, create_mode=CreateOrTruncate)
}

///|
async fn file_exists(path : String) -> Bool {
  @fs.exists(path)
}

///|
async fn run_with_timeout(args : Array[String]) -> Int32? {
  @async.with_timeout_opt(120_000, () => run(args))
}

///|
async fn main {
  cli_main()
}
