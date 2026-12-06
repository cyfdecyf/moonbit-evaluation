using @html {
  button, div, h1, input, span, table, tbody, td, th, thead, tr,
}
using @rabbita {type Val, type Html}

#derive(Eq, Debug)
struct Quote {
  symbol : String
  name : String
  price : Double
  prev_close : Double
}

#derive(Eq)
struct Model {
  filter : String
  quotes : Array[Quote]
  seed : Int64
}

#derive(Eq)
enum Msg {
  SetFilter(String)
  Refresh
}

///| 保留两位小数（核心库没有 printf 风格的格式化函数）
fn fmt2(x : Double) -> String {
  let cents = (x * 100.0).round().to_int64()
  let sign = if cents < 0L { "-" } else { "" }
  let a = if cents < 0L { -cents } else { cents }
  let r = a % 100L
  let rs = if r < 10L { "0\{r}" } else { "\{r}" }
  "\{sign}\{a / 100L}.\{rs}"
}

///| 简单的确定性伪随机（LCG），用于模拟行情刷新
fn next_seed(seed : Int64) -> Int64 {
  seed * 6364136223846793005L + 1442695040888963407L
}

fn pct(q : Quote) -> Double {
  (q.price / q.prev_close - 1.0) * 100.0
}

///|
fn row(q : Quote) -> Html {
  let change = pct(q)
  let cls = if change >= 0.0 { "up" } else { "down" }
  let sign = if change >= 0.0 { "+" } else { "" }
  tr(class="row") <| [
    td(q.symbol),
    td(q.name),
    td(class="num", fmt2(q.price)),
    td(class="num \{cls}", "\{sign}\{fmt2(change)}%"),
  ]
}

///|
fn app() -> Val[Html] {
  let init_quotes = [
    { symbol: "600519", name: "贵州茅台", price: 1523.5, prev_close: 1510.0 },
    { symbol: "300750", name: "宁德时代", price: 268.8, prev_close: 272.4 },
    { symbol: "601318", name: "中国平安", price: 56.32, prev_close: 55.1 },
    { symbol: "000001", name: "平安银行", price: 11.87, prev_close: 11.95 },
    { symbol: "688981", name: "中芯国际", price: 92.4, prev_close: 88.6 },
  ]
  let (model, emit) = @rabbita.create_pure_state(
    { filter: "", quotes: init_quotes, seed: 42L },
    update=fn(m, msg) {
      match msg {
        SetFilter(s) => { ..m, filter: s }
        Refresh => {
          let seed = next_seed(m.seed)
          let quotes = m.quotes.map(fn(q) {
            let jitter = ((seed % 1000L).to_double() / 1000.0 - 0.5) * 0.03
            { ..q, price: if q.price * (1.0 + jitter) > 0.01 { q.price * (1.0 + jitter) } else { 0.01 } }
          })
          { ..m, quotes, seed }
        }
      }
    },
  )
  model.view(m => {
    let f = m.filter.trim().to_owned()
    let shown = m.quotes.filter(fn(q) {
      f.is_empty() || q.symbol.has_prefix(f) || q.name.contains(f)
    })
    let avg_change = if shown.is_empty() {
      0.0
    } else {
      shown.fold(init=0.0, fn(acc, q) { acc + pct(q) }) / shown.length().to_double()
    }
    div(class="app") <| [
      h1("自选股 · MoonBit + rabbita"),
      div(class="toolbar") <| [
        input(
          placeholder="按代码/名称过滤",
          value=m.filter,
          on_input=emit.map(fn(s) { SetFilter(s) }),
        ),
        button(on_click=emit(Refresh), "模拟刷新"),
        span(class="summary", "显示 \{shown.length()}/\{m.quotes.length()} 只，平均涨幅 \{fmt2(avg_change)}%"),
      ],
      table(class="quotes") <| [
        thead([tr([th("代码"), th("名称"), th("最新价"), th("涨跌幅")])]),
        tbody(shown.map(row)),
      ],
    ]
  })
}

///|
fn main {
  @rabbita.new(app).mount("app")
}
