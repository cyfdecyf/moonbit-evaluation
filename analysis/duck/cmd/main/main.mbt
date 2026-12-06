fn err_str(e : @duckdb.DuckDBError) -> String {
  match e {
    Message(s) => s
  }
}

fn run(conn : @duckdb.Connection, label : String, sql : String, next : () -> Unit) -> Unit {
  let t0 = @bench.monotonic_clock_start()
  conn.query(
    sql,
    on_done=fn(qr) {
      match qr {
        Ok(result) => {
          let dt = @bench.monotonic_clock_end(t0)
          println("[\{label}] \{result.row_count()} rows, \{(dt * 1000000.0).round() / 1000.0} ms")
          for row in result.rows[:3] {
            let line = StringBuilder()
            for i, cell in row {
              if i > 0 {
                line <+ " | "
              }
              line.write_string(cell)
            }
            println("  " + line.to_string())
          }
          next()
        }
        Err(err) => {
          println("[\{label}] query failed: \{err_str(err)}")
          next()
        }
      }
    },
  )
}

///|
fn main {
  @duckdb.connect(
    on_ready=fn(result) {
      match result {
        Ok(conn) => {
          let file = "../bars.csv"
          run(conn, "全表聚合", "SELECT count(*) AS n, avg(close) AS avg_close, min(low) AS min_low, max(high) AS max_high, sum(volume) AS vol FROM read_csv('\{file}', header=true)", fn() {
            run(conn, "按日聚合(最近3天)", "SELECT to_timestamp(ts)::DATE AS d, arg_min(low, ts) AS low, arg_max(high, ts) AS high, sum(volume) AS vol FROM read_csv('\{file}', header=true) GROUP BY d ORDER BY d DESC LIMIT 3", fn() {
              run(conn, "月度收益", "WITH d AS (SELECT to_timestamp(ts)::DATE AS day, arg_max(close, ts) AS c FROM read_csv('\{file}', header=true) GROUP BY day), m AS (SELECT date_trunc('month', day) AS mo, last(c ORDER BY day) AS c FROM d GROUP BY mo) SELECT mo, round(c, 2) AS close, round((c / lag(c) OVER (ORDER BY mo) - 1) * 100, 2) AS ret_pct FROM m ORDER BY mo DESC LIMIT 3", fn() {
                conn.close(on_done=fn(_) { () })
              })
            })
          })
        }
        Err(err) => println("connect failed: \{err_str(err)}")
      }
    },
  )
}
