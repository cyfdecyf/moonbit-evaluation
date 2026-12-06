// 简单的 HTTP/1.1 keep-alive 压测客户端：每个线程持有一条长连接，持续到时限。
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
fn main() {
    let args: Vec<String> = std::env::args().collect();
    let addr = &args[1]; let path = &args[2];
    let dur: u64 = args[3].parse().unwrap(); let conns: usize = args[4].parse().unwrap();
    let stop = Arc::new(AtomicBool::new(false));
    let mut handles = Vec::new();
    for _ in 0..conns {
        let stop = stop.clone(); let addr = addr.clone(); let path = path.clone();
        handles.push(std::thread::spawn(move || {
            let stream = TcpStream::connect(&addr).expect("connect");
            stream.set_nodelay(true).unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut w = stream;
            let req = format!("GET {} HTTP/1.1\r\nHost: bench\r\nConnection: keep-alive\r\n\r\n", path);
            let mut lat: Vec<u64> = Vec::with_capacity(200_000); let mut bytes = 0usize; let mut errors = 0u64;
            let mut buf = String::new();
            while !stop.load(Ordering::Relaxed) {
                let t0 = Instant::now();
                if w.write_all(req.as_bytes()).is_err() { errors += 1; break }
                buf.clear();
                if reader.read_line(&mut buf).unwrap_or(0) == 0 { errors += 1; break }
                let status: u16 = buf.split_whitespace().nth(1).and_then(|s| s.parse().ok()).unwrap_or(0);
                let mut len = 0usize; let mut chunked = false;
                loop { buf.clear(); if reader.read_line(&mut buf).unwrap_or(0) == 0 { errors += 1; break }
                    if buf == "\r\n" { break }
                    let l = buf.to_ascii_lowercase();
                    if let Some(v) = l.strip_prefix("content-length:") { len = v.trim().parse().unwrap_or(0) }
                    if l.starts_with("transfer-encoding:") && l.contains("chunked") { chunked = true } }
                if chunked {
                    loop { buf.clear(); if reader.read_line(&mut buf).unwrap_or(0) == 0 { errors += 1; break }
                        let sz = usize::from_str_radix(buf.trim().split(';').next().unwrap_or("0"), 16).unwrap_or(0);
                        let mut chunk = vec![0u8; sz + 2]; if reader.read_exact(&mut chunk).is_err() { errors += 1; break }
                        len += sz; if sz == 0 { break } }
                } else {
                    let mut body = vec![0u8; len]; if len > 0 && reader.read_exact(&mut body).is_err() { errors += 1; break }
                }
                bytes += len; lat.push(t0.elapsed().as_micros() as u64);
                if status != 200 { errors += 1 }
            }
            (lat, bytes, errors)
        }));
    }
    std::thread::sleep(Duration::from_secs(dur));
    stop.store(true, Ordering::Relaxed);
    let mut all: Vec<u64> = Vec::new(); let mut bytes = 0usize; let mut errors = 0u64;
    for h in handles { let (lat, b, e) = h.join().unwrap(); bytes += b; all.extend(lat); }
    let n = all.len(); all.sort_unstable();
    let p = |q: f64| if n == 0 { 0 } else { all[((n as f64 - 1.0) * q) as usize] };
    println!("requests={} rps={:.0} errors={} bytes={} p50={}us p99={}us p999={}us avg={}us", n, n as f64 / dur as f64, errors, bytes, p(0.5), p(0.99), p(0.999), all.iter().sum::<u64>() / n.max(1) as u64);
}
