import http from 'node:http';
function fib(n){let a=0,b=1;for(let i=0;i<n;i++){const t=a+b;a=b;b=t}return a}
const server = http.createServer((req,res)=>{
  const url = req.url;
  if(url==='/'){res.setHeader('Content-Type','text/plain');res.end('Hello, World!');return}
  if(url==='/json'){res.setHeader('Content-Type','application/json');res.end(JSON.stringify({message:'Hello, World!',ok:true}));return}
  if(url.startsWith('/fib/')){const n=Number(url.slice(5));if(!Number.isInteger(n)||n<0||n>90){res.writeHead(400);res.end('Bad Request');return}
    res.setHeader('Content-Type','text/plain');res.end(String(fib(n)));return}
  res.writeHead(404);res.end('Not Found');
});
server.listen(8081,'127.0.0.1',()=>console.log('node listening on 8081'));
