'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { randomBytes } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { isDeepStrictEqual } = require('node:util');
const { DatabaseSync } = require('node:sqlite');
const { createRequire } = require('node:module');

const stage = process.argv[1];
const repair = process.argv[2] === 'repair';
const preflight = process.argv[2] === 'repair-preflight';
const check = process.argv[2] === 'check' || preflight;
const state = '/home/node/.n8n';
const marker = path.join(state, 'job-hunter-bootstrap.json');
const credentialName = 'Job Hunter PostgreSQL';
const names = [
  '01-collector.json', '02-details-fetcher.json', '03-job-analyzer.json',
  '04-application-generator.json', '00-orchestrator.json',
];

function importFile(type, file, project) {
  const result = spawnSync('n8n', [
    `import:${type}`, `--input=${file}`, `--projectId=${project}`,
  ], { encoding: 'utf8', timeout: 60000 });
  if (result.status !== 0) {
    throw new Error(`n8n ${type} import failed. Check the owner project and n8n version, then rerun --init-workflows.`);
  }
}

async function validateCredential(id) {
  const file = path.join(stage, 'credential-check.json');
  try {
    const result = spawnSync('n8n', [
      'export:credentials', `--id=${id}`, '--decrypted', `--output=${file}`,
    ], { timeout: 60000 });
    if (result.status !== 0) throw new Error();
    const [credential] = JSON.parse(fs.readFileSync(file, 'utf8'));
    const data = typeof credential.data === 'string' ? JSON.parse(credential.data) : credential.data;
    if (credential.id !== id || credential.type !== 'postgres' || data.host !== 'postgres' ||
      Number(data.port) !== 5432 || data.database !== 'jobhunter' || data.ssl !== 'disable' ||
      !['jobhunter', 'jobhunter_runtime'].includes(data.user) || data.sshTunnel) throw new Error();
    const cliRequire = createRequire(fs.realpathSync('/usr/local/bin/n8n'));
    const nodesRequire = createRequire(cliRequire.resolve('n8n-nodes-base/package.json'));
    const promiseRequire = createRequire(nodesRequire.resolve('pg-promise'));
    const { Client } = promiseRequire('pg');
    const client = new Client({ ...data, ssl: false, connectionTimeoutMillis: 5000 });
    try {
      await client.connect();
      await client.query('SELECT 1');
    } finally {
      await client.end();
    }
  } catch {
    throw new Error('The saved n8n PostgreSQL credential could not connect. Check PostgreSQL and use --repair-credential for a bootstrap-managed credential.');
  } finally {
    if (fs.existsSync(file)) fs.unlinkSync(file);
  }
}

async function main() {
  const password = fs.readFileSync(0, 'utf8').replace(/\n$/, '');
  if (!check && !password) throw new Error('PostgreSQL password unavailable. Check the postgres service and .env.');
  process.umask(0o077);
  const db = new DatabaseSync(path.join(state, 'database.sqlite'), { readOnly: true });
  const owner = db.prepare(`
    SELECT p.id FROM "user" u
    JOIN project_relation r ON r."userId" = u.id
    JOIN project p ON p.id = r."projectId" AND p.type = 'personal'
    WHERE u."roleSlug" = 'global:owner' AND coalesce(u.email, '') <> ''
  `).get();
  if (!owner) throw new Error('Complete the n8n owner setup in your browser, then rerun --init-workflows.');

  const workflows = names.map(name => ({
    file: path.join(stage, name),
    workflow: JSON.parse(fs.readFileSync(path.join(stage, name), 'utf8')),
  }));
  const workflowById = db.prepare(`
    SELECT w.nodes, w.connections, w.active, w."activeVersionId", s."projectId"
    FROM workflow_entity w LEFT JOIN shared_workflow s
      ON s."workflowId" = w.id AND s.role = 'workflow:owner'
    WHERE w.id = ?
  `);
  const credentialById = db.prepare(`
    SELECT c.name, c.type, s."projectId"
    FROM credentials_entity c LEFT JOIN shared_credentials s
      ON s."credentialsId" = c.id AND s.role = 'credential:owner'
    WHERE c.id = ?
  `);
  const existingMarker = fs.existsSync(marker);
  const bootstrap = existingMarker
    ? JSON.parse(fs.readFileSync(marker, 'utf8'))
    : { project: owner.id, credential: randomBytes(8).toString('hex') };
  if (bootstrap.project !== owner.id || !/^[a-f0-9]{16}$/.test(bootstrap.credential)) {
    throw new Error('Bootstrap state does not match the n8n owner project. Inspect existing workflows in n8n.');
  }

  const pending = [];
  const bindings = new Set();
  const missing = [];
  for (const { file, workflow } of workflows) {
    workflow.active = false;
    for (const node of workflow.nodes) {
      if (node.type === 'n8n-nodes-base.postgres') {
        node.credentials = { postgres: { id: bootstrap.credential, name: credentialName } };
      }
      if (node.type === 'n8n-nodes-base.scheduleTrigger') node.disabled = true;
    }

    const stored = workflowById.get(workflow.id);
    if (!stored) {
      pending.push({ file, workflow });
    } else if (check && !preflight) {
      let nodes = JSON.parse(stored.nodes);
      if (stored.activeVersionId) {
        const published = db.prepare('SELECT nodes FROM workflow_history WHERE "versionId" = ?').get(stored.activeVersionId);
        if (!published) throw new Error(`The published version of workflow ${workflow.id} could not be found.`);
        nodes = [...nodes, ...JSON.parse(published.nodes)];
      }
      for (const n of nodes.filter(n => n.type === 'n8n-nodes-base.postgres')) {
        if (n.credentials?.postgres?.id) bindings.add(n.credentials.postgres.id);
        else missing.push(workflow.id);
      }
    } else if (!repair && !check && (!existingMarker || stored.projectId !== owner.id || stored.active ||
      stored.activeVersionId ||
      !isDeepStrictEqual(JSON.parse(stored.nodes), workflow.nodes) ||
      !isDeepStrictEqual(JSON.parse(stored.connections), workflow.connections))) {
      throw new Error(`Workflow ID ${workflow.id} already exists with different state. Inspect it in n8n before continuing.`);
    }
  }

  const credential = credentialById.get(bootstrap.credential);
  if ((repair || check) && (!existingMarker || !credential)) {
    throw new Error('No existing bootstrap-managed credential found. Inspect credentials in n8n.');
  }
  if (credential && (!existingMarker || credential.projectId !== owner.id ||
    credential.type !== 'postgres' || credential.name !== credentialName)) {
    throw new Error('The bootstrap credential ID is already in use. Inspect the n8n owner project.');
  }
  if (preflight) {
    db.close();
    return;
  }
  if (check) {
    if (pending.length || missing.length || !bindings.size) {
      throw new Error('Some Job Hunter workflows or PostgreSQL bindings are missing. Complete bootstrap or inspect the workflows in n8n.');
    }
    for (const id of bindings) await validateCredential(id);
    db.close();
    console.log('The PostgreSQL credentials bound to Job Hunter were tested.');
    return;
  }
  if (!existingMarker) fs.writeFileSync(marker, JSON.stringify(bootstrap), { flag: 'wx' });
  if (!credential || repair) {
    const file = path.join(stage, 'credential.json');
    const data = { host: 'postgres', port: 5432, database: 'jobhunter', user: 'jobhunter_runtime', password, ssl: 'disable' };
    fs.writeFileSync(file, JSON.stringify([{ id: bootstrap.credential, name: credentialName, type: 'postgres', data }]));
    try {
      importFile('credentials', file, owner.id);
      if (credentialById.get(bootstrap.credential)?.projectId !== owner.id) {
        throw new Error('n8n did not register the PostgreSQL credential in the owner project.');
      }
    } finally {
      fs.unlinkSync(file);
    }
  }
  await validateCredential(bootstrap.credential);
  if (repair) {
    db.close();
    console.log('The bootstrap-managed PostgreSQL credential was repaired and tested.');
    return;
  }
  for (const { file, workflow } of pending) {
    if (workflowById.get(workflow.id)) {
      throw new Error(`Workflow ${workflow.id} appeared during import. Inspect the owner project before retrying.`);
    }
    fs.writeFileSync(file, JSON.stringify(workflow));
    importFile('workflow', file, owner.id);
    if (workflowById.get(workflow.id)?.projectId !== owner.id) {
      throw new Error(`n8n did not register workflow ${workflow.id} in the owner project.`);
    }
  }
  db.close();
  console.log('Five workflows ready. The schedule is disabled. Run the pipeline manually in n8n.');
}

main().catch(error => {
  if (error.code?.startsWith('ERR_SQLITE')) {
    console.error('ERROR: Cannot read n8n SQLite state. Use the repository n8n image and wait for owner setup.');
  } else {
    console.error(`ERROR: ${error.message}`);
  }
  process.exitCode = 1;
});
