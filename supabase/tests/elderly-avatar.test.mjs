// node --experimental-strip-types --test supabase/tests/elderly-avatar.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { handle } from '../functions/elderly-avatar/handler.ts';

test('same request after revocation never reaches privileged storage', async () => {
  const family = crypto.randomUUID(), profile = crypto.randomUUID();
  const path = family + '/' + profile + '/' + crypto.randomUUID() + '.png';
  const url = 'https://example.invalid/?family_id=' + family + '&profile_id=' + profile;
  const headers = { Authorization: 'Bearer simulated' };
  let allowed = path, downloads = 0, valid = true, privileged = 0;
  const env = name => {
    if (name === 'SUPABASE_SERVICE_ROLE_KEY') privileged++;
    return 'mock';
  };
  const send = async (endpoint, options) => {
    if (endpoint.includes('/storage/')) {
      downloads++;
      assert.ok(endpoint.endsWith('/elderly-avatars/' + path));
      return new Response(new Uint8Array([1, 2]), { headers: { 'Content-Type': 'image/png' } });
    }
    assert.equal(options.headers.Authorization, headers.Authorization);
    if (endpoint.endsWith('/auth/v1/user')) return Response.json({ id: profile }, {status:valid ? 200 : 401});
    assert.ok(endpoint.endsWith('/rpc/get_elderly_avatar'));
    return Response.json(allowed);
  };
  const run = (params = {headers}, suffix = '') =>
    handle(new Request(url + suffix, params), env, send);
  assert.equal((await run({})).status, 401);
  assert.equal((await run({headers, method:'POST'})).status, 405);
  assert.equal((await run({headers}, '&path=evil')).status, 400);
  assert.equal((await handle(new Request(url.replace(profile, 'bad'), {headers}), env, send)).status, 400);
  const image = await run();
  assert.equal(image.status, 200);
  assert.deepEqual([...new Uint8Array(await image.arrayBuffer())], [1,2]);
  assert.equal(image.headers.get('cache-control'), 'private, no-store, max-age=0');
  allowed = null;
  assert.equal((await run()).status, 404);
  allowed = path.replace(family, profile);
  assert.equal((await run()).status, 404);
  valid = false;
  assert.equal((await run()).status, 401);
  assert.equal(downloads, 1);
  assert.equal(privileged, 1);
});
