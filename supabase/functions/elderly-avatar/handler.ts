const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const file = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/;
const cache = { 'Cache-Control': 'private, no-store, max-age=0', 'X-Content-Type-Options': 'nosniff' };

function error(status: number) {
  return Response.json({ error: status === 404 ? 'avatar_unavailable' : 'request_failed' },
    { status, headers: cache });
}

export async function handle(req: Request, env: (name: string) => string | undefined,
  send: typeof fetch = fetch): Promise<Response> {
  if (req.method !== 'GET') return error(405);
  const Authorization = req.headers.get('Authorization');
  if (!Authorization || !/^Bearer \S+$/i.test(Authorization)) return error(401);
  const params = new URL(req.url).searchParams;
  const family = params.get('family_id'), profile = params.get('profile_id');
  if (params.size !== 2 || !family || !profile || !uuid.test(family) || !uuid.test(profile)) {
    return error(400);
  }

  try {
    const base = env('SUPABASE_URL'), apikey = env('SUPABASE_ANON_KEY');
    if (!base || !apikey) return error(500);
    const options = {
      headers: { Authorization, apikey }, redirect: 'error' as const,
      signal: AbortSignal.timeout(12000),
    };
    // Validate with Supabase Auth. PostgREST derives auth.uid() from this same JWT.
    const user = await send(base + '/auth/v1/user', options);
    if (!user.ok) return error([401,403].includes(user.status) ? 401 : 502);
    if (!uuid.test((await user.json())?.id)) return error(401);

    const result = await send(base + '/rest/v1/rpc/get_elderly_avatar', {
      ...options, method: 'POST', headers: { ...options.headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_family_id: family, p_profile_id: profile }),
    });
    if (!result.ok) return error(result.status === 401 ? 401 : 502);
    const path = await result.json();
    const prefix = family + '/' + profile + '/';
    if (typeof path !== 'string' || !path.startsWith(prefix) || !file.test(path.slice(prefix.length))) {
      return error(404);
    }

    // Never forward the caller's headers to privileged Storage.
    const secret = env('SUPABASE_SERVICE_ROLE_KEY');
    if (!secret) return error(500);
    const image = await send(base + '/storage/v1/object/authenticated/elderly-avatars/' + path, {
      ...options, headers: { apikey: secret, Authorization: 'Bearer ' + secret },
    });
    if (!image.ok) {
      if ([400,404].includes(image.status)) {
        const body = await image.json();
        if (body?.code === 'NoSuchKey' || body?.message === 'Object not found') return error(404);
      }
      return error(502);
    }
    const type = image.headers.get('content-type')?.split(';')[0];
    if (!type || !['image/jpeg','image/png','image/webp'].includes(type)) return error(502);
    return new Response(image.body, { headers: { ...cache, 'Content-Type': type } });
  } catch {
    return error(502);
  }
}
