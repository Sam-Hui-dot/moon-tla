///|
// Node and moonrun provide synchronous file I/O. Drive the shared CLI
// directly without a timer or an asynchronous filesystem event loop.
fn run_inline(f : async () -> Unit noraise + nocancel) = "%async.run"

///|
async fn handle_cancel(
  f : async () -> Unit noraise,
  handler~ : async () -> Unit noraise + nocancel,
) -> Unit noraise + nocancel = "%async.capture_cancellation"

///|
fn main {
  run_inline(() => handle_cancel(cli_main, handler=() => @env.exit(2)))
}

///|
#warnings("-unused_async")
async fn read_text(path : String) -> String {
  host_read(path)
}

///|
#warnings("-unused_async")
async fn write_text(path : String, content : String) -> Unit {
  host_write(path, content)
}

///|
#warnings("-unused_async")
async fn file_exists(path : String) -> Bool {
  host_exists(path)
}
