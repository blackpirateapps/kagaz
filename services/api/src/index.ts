import { createClient } from '@libsql/client/web';
import type { Client } from '@libsql/client/web';
import { authenticate, authRoute } from './auth.ts';
import { ApiError, fail, json, missing } from './common.ts';
import { importsRoute } from './imports.ts';
import type { Env } from './common.ts';
import { attachmentsRoute, documentsRoute, reconcile, vaultRoute } from './records.ts';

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
