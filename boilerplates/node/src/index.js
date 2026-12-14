console.log("Starting boilerplate app...");
console.log("PROJECT_ENV: " + process.env.PROJECT_ENV + " | NODE_ENV: " + process.env.NODE_ENV);
console.log("ARGS: ", process.argv);

// The base image exposes port 8000, docker-compose.yml maps it to port 80 of APP_IP
require('http').createServer((req, res) => {
	res.writeHead(200, {'Content-Type': 'text/plain'});
	res.end('Hello World. Here starts your new project\n');
}).listen(8000, () => console.log('(Boilerplate) Node app is listening on port 8000'));
