'use strict';

const http = require('node:http');
const fs = require('node:fs/promises');
const path = require('node:path');
const routes = {
  '/remotive': ['remotive.json', 'application/json'],
  '/cv': ['cv-lv.json', 'application/json'],
  '/listing': ['listing.html', 'text/html'],
  '/details': ['details.html', 'text/html'],
};
let invalid = false;
let delay = false;
let includeChangedVacancy = false;

http.createServer(async (req, res) => {
  const { pathname } = new URL(req.url, 'http://fixture');
  const read = name => fs.readFile(path.join(__dirname, name), 'utf8');
  if (pathname === '/health' || pathname === '/control') {
    if (pathname === '/control') {
      const flags = new URL(req.url, 'http://fixture').searchParams;
      invalid = flags.get('invalid') === '1';
      delay = flags.get('delay') === '1';
      includeChangedVacancy = flags.get('changed') === '1';
    }
    res.end('ok');
    return;
  }
  if (routes[pathname]) {
    const [file, type] = routes[pathname];
    res.setHeader('content-type', type);
    if (delay) await new Promise(resolve => setTimeout(resolve, 1200));
    const content = await read(file);
    res.end(includeChangedVacancy && pathname === '/remotive'
      ? content.replace('MLOps Engineer', 'Senior MLOps Engineer')
      : content);
    return;
  }
  if (pathname !== '/v1/chat/completions') {
    res.writeHead(404).end();
    return;
  }
  let body = '';
  for await (const chunk of req) body += chunk;
  const analysis = Boolean(JSON.parse(body).response_format);
  const content = analysis ? await read('analysis.json') : await read('draft.txt');
  res.setHeader('content-type', 'application/json');
  res.end(JSON.stringify({
    model: 'synthetic-fixture',
    choices: [{ finish_reason: 'stop', message: { content: invalid && analysis ? '{invalid' : content } }],
  }));
}).listen(8080, '0.0.0.0');
