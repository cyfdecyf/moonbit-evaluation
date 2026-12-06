///|
#derive(@json.ToJson)
struct Msg {
  message : String
  ok : Bool
}

///|
fn fib(n : Int64) -> Int64 {
  let mut a : Int64 = 0L
  let mut b : Int64 = 1L
  for _ in 0L..<n {
    let t = a + b
    a = b
    b = t
  }
  a
}

///|
async fn main {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:8080"), reuse_addr=true)
  println("listening on \{server.local_addr()}")
  server.run_forever() <| ((
    request : @http.RequestHeader,
    conn : @http.ServerConnection,
  ) => {
    match request.path {
      "/" => {
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "text/plain",
        })
        conn.text.write_string("Hello, World!")
        conn.end_response()
      }
      "/json" => {
        let body = @json.to_json(Msg::{ message: "Hello, World!", ok: true, }).stringify()
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "application/json",
        })
        conn.text.write_string(body)
        conn.end_response()
      }
      _ =>
        if request.path.has_prefix("/fib/") {
          let n = @string.parse_int64(request.path[5:])
          if n < 0L || n > 90L {
            conn..send_response(400, "Bad Request").end_response()
          } else {
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "text/plain",
            })
            conn.text.write_string(fib(n).to_string())
            conn.end_response()
          }
        } else {
          conn..send_response(404, "Not Found").end_response()
        }
    }
  })
}
