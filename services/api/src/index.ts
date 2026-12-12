import { createClient } from '@libsql/client/web';
import type { Client } from '@libsql/client/web';
import { authenticate, authRoute } from './auth.ts';
import { ApiError, fail, json, missing, random } from './common.ts';
import { importsRoute } from './imports.ts';
import type { Env } from './common.ts';
import { attachmentsRoute, documentsRoute, reconcile, vaultRoute } from './records.ts';

function invitePage() {
  const nonce = random();
  // The invitation stays in the URL fragment and never reaches this handler.
  return new Response(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Kagaz invitation</title>
<style nonce="${nonce}">
:root{color-scheme:light dark;font:1.1rem system-ui}
main{max-width:34rem;margin:12vh auto;padding:0 1rem}
input{width:100%;max-width:30em;box-sizing:border-box;font:inherit}
</style>
<main>
<h1>Kagaz invitation</h1>
<p id="invalid">Open the full invitation link to continue.</p>
<section id="invite" hidden>
<p><a id="open">Open Kagaz to sign up</a></p>
<p>If Kagaz is missing, install the app from the person who invited you. You can also paste this code into Create account with invite.</p>
<label>Invitation code <input id="code" type="text" readonly spellcheck="false" autocomplete="off"></label>
</section>
</main>
<script nonce="${nonce}">
const code = location.hash.slice(1);
if (/^[A-Za-z0-9_-]{43}$/.test(code)) {
  document.getElementById('code').value = code;
  document.getElementById('open').href = 'kagaz://invite/' + code;
  document.getElementById('invite').hidden = false;
  document.getElementById('invalid').hidden = true;
}
</script>
</html>`, {headers: {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store',
    'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; frame-ancestors 'none'; base-uri 'none'`,
  }});
}

export async function handle(request: Request, env: Env, db: Client): Promise<Response> {
  try {
    const url = new URL(request.url);
    if (url.protocol !== 'https:' && !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
      return fail(400, 'https_required');
    }
    if (request.method === 'GET' && url.pathname === '/.well-known/assetlinks.json') {
      if (!env.ANDROID_ASSET_LINKS) return missing();
      return json(JSON.parse(env.ANDROID_ASSET_LINKS));
    }
    if (request.method === 'GET' && url.pathname === '/.well-known/apple-app-site-association') {
      if (!env.IOS_ASSOCIATED_APP_IDS) return missing();
      return json({webcredentials: {apps: JSON.parse(env.IOS_ASSOCIATED_APP_IDS)}});
    }
    if (request.method === 'GET' && url.pathname === '/invite') return invitePage();
    const parts = url.pathname.split('/').slice(1);
    const [version, section, id, resource, attachmentId, action] = parts;
    if (version !== 'v1' || !section || parts.length > 6 || parts.some((part) => !part)) return missing();
    if (section === 'health' && parts.length === 2 && request.method === 'GET') return json({ok: true});
    if (section === 'auth') {
      const route = parts.slice(2).join('/');
      const publicRoute = [
        'register/start', 'register/finish', 'signin/start', 'signin/finish',
        'password/register', 'password/signin',
      ].includes(route);
      return await authRoute(request, db, env, route,
        publicRoute ? undefined : await authenticate(request, db));
    }
    if (section === 'imports') return await importsRoute(request, url, db, env, parts.slice(2));
    const session = await authenticate(request, db);
    if (section === 'vault' && parts.length <= 3) return await vaultRoute(request, db, session, id);
    if (section === 'documents' && parts.length <= 3) return await documentsRoute(request, url, db, session.account, id);
    if (section === 'documents' && resource === 'attachments') {
      return await attachmentsRoute(request, url, db, env, session.account, id, attachmentId, action);
    }
    return missing();
  } catch (error) {
    // Exceptions from database, credentials, or storage can contain request data.
    if (error instanceof ApiError) return json({error: {code: error.code}}, error.status);
    return json({error: {code: 'service_unavailable'}}, 503);
  }
}

function database(env: Env) {
  return createClient({url: env.TURSO_URL, authToken: env.TURSO_TOKEN || undefined});
}

export default {
  async fetch(request, env) {
    const db = database(env);
    try {
      return await handle(request, env, db);
    } finally {
      db.close();
    }
  },
  async scheduled(_event, env) {
    const db = database(env);
    try {
      await reconcile(db, env.ATTACHMENTS);
    } finally {
      db.close();
    }
  },
} satisfies ExportedHandler<Env>;
