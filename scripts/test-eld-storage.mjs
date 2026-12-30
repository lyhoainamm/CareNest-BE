// Node 22. Run only with three dedicated test accounts on the intended project.
import { emitKeypressEvents } from 'node:readline';
import { stdin, stdout } from 'node:process';
import { randomUUID } from 'node:crypto';
import { crc32, deflateSync } from 'node:zlib';

const url = process.env.SUPABASE_URL?.trim().replace(/\/$/, '');
const key = process.env.SUPABASE_PUBLISHABLE_KEY?.trim();
const bucket = '/storage/v1/object/elderly-avatars';
class CheckError extends Error {}
function check(value, message = 'Kết quả không đúng dự kiến') {
  if (!value) throw new CheckError(message);
}
function uuid(value) {
  check(/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(value), 'UUID không hợp lệ');
  return value;
}

async function credentials() {
  if (!stdin.isTTY || !stdout.isTTY) throw new CheckError('Cần terminal tương tác');
  emitKeypressEvents(stdin);
  const wasRaw = stdin.isRaw;
  stdin.setRawMode(true);
  stdin.resume();

  function ask(label, hidden = false) {
    stdout.write(label + ': ');
    return new Promise((resolve, reject) => {
      const chars = [];
      function onKey(text, key) {
        const cancel = key.ctrl && (key.name === 'c' || key.name === 'd');
        if (cancel || key.name === 'return' || key.name === 'enter') {
          stdin.off('keypress', onKey);
          stdout.write('\n');
          const value = chars.join('');
          if (cancel) reject(new CheckError('Đã hủy'));
          else if (!value) reject(new CheckError('Thiếu thông tin đăng nhập'));
          else resolve(value);
        } else if (key.name === 'backspace') {
          if (chars.length) {
            chars.pop();
            stdout.write('\b \b');
          }
        } else if (text && !key.ctrl && !key.meta && !/[\x00-\x1f\x7f-\x9f]/u.test(text)) {
          chars.push(...text);
          stdout.write(hidden ? '*'.repeat([...text].length) : text);
        }
      }
      stdin.on('keypress', onKey);
    });
  }

  try {
    const accounts = [];
    for (const label of ['A', 'B', 'C']) {
      const email = (await ask('Email ' + label)).trim().toLowerCase();
      if (!email) throw new CheckError('Thiếu email ' + label);
      const password = await ask('Mật khẩu ' + label, true);
      accounts.push({ label, email, password });
    }
    return accounts;
  } finally {
    stdin.setRawMode(wasRaw);
    stdin.pause();
  }
}

function png(red) {
  function chunk(type, data) {
    const bytes = Buffer.concat([Buffer.from(type), data]);
    const result = Buffer.alloc(bytes.length + 8);
    result.writeUInt32BE(data.length);
    bytes.copy(result, 4);
    result.writeUInt32BE(crc32(bytes), bytes.length + 4);
    return result;
  }
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a', 'hex'),
    chunk('IHDR', Buffer.from('00000001000000010802000000', 'hex')),
    chunk('IDAT', deflateSync(Buffer.from([0, red, 150, 100]))),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

async function request(token, path, method = 'GET', data) {
  const headers = { apikey: key };
  if (token) headers.Authorization = 'Bearer ' + token;
  const binary = Buffer.isBuffer(data);
  if (data !== undefined) headers['Content-Type'] = binary ? 'image/png' : 'application/json';
  if (binary) headers['x-upsert'] = 'false';
  try {
    const response = await fetch(url + path, {
      method, headers, body: binary ? data : JSON.stringify(data),
      signal: AbortSignal.timeout(15000), redirect: 'error',
    });
    const bytes = Buffer.from(await response.arrayBuffer());
    let json;
    if (!response.ok || method !== 'GET') {
      try { json = JSON.parse(bytes.toString()); } catch { /* Never print raw responses. */ }
    }
    return { ok: response.ok, status: response.status, bytes, json, headers: response.headers };
  } catch {
    throw new CheckError('Lỗi mạng hoặc quá thời gian');
  }
}
function success(r) {
  check(r.ok, 'HTTP ' + r.status);
  check(!r.bytes.length || r.json !== undefined, 'Phản hồi không phải JSON');
  return r.json;
}
const call = (t, name, args = {}) => request(t, '/rest/v1/rpc/' + name, 'POST', args);
const rpc = async (...args) => success(await call(...args));
const download = (t, path) => request(t, bucket + '/' + path);
const upload = (t, path, bytes, method = 'POST') => request(t, bucket + '/' + path, method, bytes);
const remove = (t, path) => request(t, bucket, 'DELETE', { prefixes: [path] });

function missing(r) {
  return [400, 404].includes(r.status) && (r.json?.code === 'NoSuchKey'
    || /^(object not found|the resource was not found)$/i.test(r.json?.message));
}
function forbidden(r) {
  return [400, 403].includes(r.status) &&
    (['AccessDenied', '42501'].includes(r.json?.code)
    || /row.level security|access denied|permission denied/i.test(r.json?.message));
}
function denied(r, allowHidden = false) {
  check(forbidden(r) || (allowHidden && missing(r)), 'Chưa chứng minh bị chặn · HTTP ' + r.status);
}

// Never print response bodies, request headers, URLs or arbitrary server strings.
async function observe(label, pending) {
  let r;
  try { r = await pending; }
  catch { throw new CheckError(label + ' · Lỗi mạng hoặc quá thời gian'); }
  const data = r.json;
  const type = Array.isArray(data) ? 'array' : data === null ? 'null'
    : data !== undefined ? typeof data : r.bytes.length ? 'binary/text' : 'empty';
  const code = data?.code ?? data?.error;
  const known = ['NoSuchKey', 'NoSuchBucket', 'AccessDenied', 'InvalidJWT', 'InvalidToken',
    'Unauthorized', 'Forbidden', 'not_found', 'Not Found', '42501', 'InternalError'];
  console.log(label, 'HTTP', r.status, type, 'n=', Array.isArray(data) ? data.length : '-',
    'Storage=', known.includes(code) ? code : code == null ? '-' : 'unknown');
  return r;
}

async function run(accounts) {
  const rows = [], sessions = [], objects = new Set();
  let A, B, C, family, profile, assignment, caregiver, step, failed = false;
  let creating = false, assigning = false, interrupted = false;
  const interrupt = () => { interrupted = true; };
  process.on('SIGINT', interrupt);
  const name = 'ELD-Test-' + randomUUID();
  function report(ok, error) {
    if (!ok) failed = true;
    rows.push({ 'Kiểm tra': step, 'Kết quả': ok ? 'PASS' : 'FAIL',
      'Chi tiết': ok ? '' : error instanceof CheckError ? error.message : 'Lỗi không xác định' });
  }
  async function test(label, fn, cleanup = false) {
    step = label;
    try {
      if (!cleanup) check(!interrupted, 'Đã hủy');
      await fn();
      report(true);
    }
    catch (e) { report(false, e); if (!cleanup) throw e; }
  }
  const clean = (label, fn) => test('Dọn · ' + label, fn, true);
  const scope = () => ({ p_family_id: family });
  const ids = () => ({ ...scope(), p_profile_id: profile });
  const avatar = () => rpc(A, 'get_elderly_avatar', ids());
  const set = path => rpc(A, 'set_elderly_avatar', { ...ids(), p_photo_path: path });
  async function families(t) {
    const list = await rpc(t, 'list_my_families');
    check(Array.isArray(list));
    return list;
  }
  async function member(t, role) {
    const row = (await families(t)).find(r => r.family_id === family);
    check(row?.family_name === name && row.role === role, 'Sai gia đình hoặc vai trò');
    return uuid(row.member_id);
  }
  async function join(t, role) {
    const [invite] = await rpc(A, 'create_family_invitation', { ...scope(), p_role: role });
    check(/^\d{6}$/.test(invite?.code));
    check(await rpc(t, 'accept_family_invitation', { p_code: invite.code }) === family);
    return member(t, role);
  }
  const edge = t => request(t, '/functions/v1/elderly-avatar?family_id=' + family + '&profile_id=' + profile);
  function noStore(r) {
    const controls = r.headers.get('cache-control')?.toLowerCase().split(/,\s*/);
    return ['private', 'no-store', 'max-age=0'].every(item => controls?.includes(item));
  }
  function image(r, data) {
    return r.status === 200 && noStore(r) && r.headers.get('content-type')?.split(';')[0] === 'image/png'
      && r.bytes.equals(data);
  }
  function hidden(r) {
    if (r.status !== 404 || !noStore(r)) return false;
    try { return JSON.parse(r.bytes.toString()).error === 'avatar_unavailable'; }
    catch { return false; }
  }
  async function read(t, path, data) {
    check(await avatar() === path);
    const r = await edge(t);
    check(image(r, data), 'Sai PNG hoặc Cache-Control · HTTP ' + r.status);
  }
  async function blocked(t, path, data) {
    const r = await edge(t);
    check(t ? hidden(r) : r.status === 401, 'Edge không chặn đúng · HTTP ' + r.status);
    await read(A, path, data);
    if (t) await families(t);
  }
  async function direct(t, path) {
    const root = '/storage/v1/';
    const file = 'elderly-avatars/' + path;
    const probes = [
      download(t, path),
      request(t, root + 'object/authenticated/' + file),
      request(t, root + 'render/image/authenticated/' + file + '?width=64'),
      request(t, root + 'object/sign/' + file, 'POST', { expiresIn: 60 }),
    ];
    for (const result of await Promise.all(probes)) denied(result, true);
    // The public route can hide the entire private bucket. Verify the exact
    // path independently through owner LIST and the authorized Edge read.
    const publicRead = await request(t, root + 'object/public/' + file);
    if ([400, 404].includes(publicRead.status) &&
        (publicRead.json?.code === 'NoSuchBucket' || publicRead.json?.message === 'Bucket not found')) {
      check(await listed(path));
    } else denied(publicRead, true);
    const batch = await request(t, root + 'object/sign/elderly-avatars', 'POST',
      { paths: [path], expiresIn: 60 });
    if (!batch.ok) denied(batch, true);
    else {
      const [row] = Array.isArray(batch.json) ? batch.json : [];
      check(batch.json?.length === 1 && row?.path === path && !row.signedURL && !row.signedUrl
        && /^(object not found|access denied|the resource was not found|either the object does not exist or you do not have access to it)$/i.test(row.error),
        'Chưa xác nhận chặn ký hàng loạt');
    }
  }
  async function listed(path) {
    const split = path.lastIndexOf('/');
    const search = path.slice(split + 1);
    const r = await observe('LIST', request(A, '/storage/v1/object/list/elderly-avatars',
      'POST', { prefix: path.slice(0, split), search, limit: 100 }));
    check(r.status === 200 && Array.isArray(r.json) &&
      r.json.every(row => typeof row?.name === 'string'), 'LIST không xác định · HTTP ' + r.status);
    if (r.json.some(row => row.name === search)) return true;
    check(r.json.length < 100, 'LIST chưa trả hết kết quả');
    return false;
  }
  async function diagnoseRevocation(path, pngBytes) {
    // Identical URL and JWT, once per user. Collect all controls even if one fails.
    const probes = [
      ['B · get_elderly_avatar', call(B, 'get_elderly_avatar', ids()), 'rpc'],
      ['B · get_elderly_profile', call(B, 'get_elderly_profile', ids()), 'rpc'],
      ['B · Edge URL cũ', edge(B), 'blocked'],
      ['A · Edge', edge(A), 'allowed'],
      ['C · Edge', edge(C), 'allowed'],
      ['B · Storage', download(B, path), 'direct'],
    ];
    const results = await Promise.allSettled(probes.map(([, response]) => response));
    const failures = [];
    const diagnostics = results.map((result, i) => {
      const [label, , type] = probes[i];
      if (result.status === 'rejected') {
        failures.push(label);
        return { 'Sau thu hồi': label, HTTP: 'Lỗi mạng / timeout' };
      }
      const r = result.value;
      const matches = r.bytes.equals(pngBytes);
      const rpcNull = r.status === 200 && r.json === null;
      const valid = type === 'rpc' ? rpcNull
        : type === 'allowed' ? image(r, pngBytes)
        : type === 'blocked' ? hidden(r)
        : !matches && (forbidden(r) || missing(r));
      if (!valid) failures.push(label);

      // Only conventional cache metadata; never print headers wholesale or profile bodies.
      const cf = r.headers.get('cf-cache-status') ?? '';
      const age = r.headers.get('age') ?? '';
      const control = r.headers.get('cache-control')?.split(',')
        .map(v => v.trim())
        .filter(v => /^(private|public|no-cache|no-store|immutable|must-revalidate|proxy-revalidate|no-transform|(s-maxage|max-age|stale-while-revalidate|stale-if-error)=\d+)$/i.test(v));
      return {
        'Sau thu hồi': label, HTTP: r.status,
        'cf-cache-status': /^(HIT|MISS|BYPASS|DYNAMIC|EXPIRED|STALE|REVALIDATED|UPDATING|NONE|UNKNOWN)$/i.test(cf) ? cf : '-',
        age: /^\d+$/.test(age) ? age : '-',
        'cache-control': control?.join(', ') || '-',
        'Phản hồi': type === 'rpc'
          ? (rpcNull ? 'null' : r.ok ? 'Không phải null' : 'Lỗi RPC')
          : matches ? 'Khớp PNG mới' : r.ok ? 'Khác PNG mới' : 'Không trả ảnh',
      };
    });
    console.table(diagnostics);
    check(!failures.length, 'Không đạt · ' + failures.join(', '));
  }
  async function erase(path, cleanup = false) {
    check(objects.has(path));
    await member(A, 'owner');
    const present = await listed(path);
    check(present || cleanup, 'LIST không thấy ảnh trước DELETE');
    if (present) {
      const r = await observe('DELETE', remove(A, path));
      check(r.ok, 'DELETE thất bại · HTTP ' + r.status);
      check(Array.isArray(r.json), 'DELETE không trả mảng');
      check(r.json.length === 1 && r.json[0]?.name === path,
        'DELETE chưa xác nhận đúng object');
    }
    // Direct downloads are denied even before deletion. Verify via owner LIST.
    check(!await listed(path), 'LIST vẫn thấy object');
    await member(A, 'owner');
    objects.delete(path);
  }
  async function revoke() {
    await rpc(A, 'revoke_care_assignment', { ...scope(), p_assignment_id: assignment });
    const list = await rpc(A, 'list_care_assignments', scope());
    check(Array.isArray(list) && !list.some(r => r.assignment_id === assignment && !r.revoked_at));
    assignment = null;
  }
  async function detach() {
    const current = await avatar();
    if (current == null) return;
    check(objects.has(current), 'Ảnh ngoài phạm vi kiểm thử');
    check(await set(null) === current && await avatar() === null);
  }
  try {
    await test('Đăng nhập A, B, C và kiểm tra điều kiện', async () => {
      const users = new Set();
      for (const { label, email, password } of accounts) {
        const r = await request(null, '/auth/v1/token?grant_type=password', 'POST', { email, password });
        check(r.ok, 'Đăng nhập ' + label + ' · HTTP ' + r.status);
        const token = r.json?.access_token;
        check(typeof token === 'string' && token.length);
        sessions.push(token);
        users.add(uuid(r.json?.user?.id));
      }
      [A, B, C] = sessions;
      check(users.size === 3 && new Set(sessions).size === 3, 'Cần ba tài khoản riêng');
      for (const t of [A, B]) check((await families(t)).every(r => ['owner','caregiver'].includes(r.role)));
      check(!(await families(C)).length, 'C đã thuộc gia đình');
    });
    let first, second;
    const one = png(40), two = png(200);
    await test('A tạo gia đình riêng, C tham gia, tạo hồ sơ', async () => {
      creating = true;
      const created = uuid(await rpc(A, 'create_family', { p_name: name }));
      const row = (await families(A)).find(r => r.family_id === created);
      check(row?.role === 'owner' && row.family_name === name, 'Không xác minh được nhóm mới');
      family = created;
      creating = false;
      const elderly = await join(C, 'elderly');
      profile = uuid(await rpc(A, 'create_elderly_profile', {
        ...scope(), p_member_id: elderly,
        p_data: { full_name: 'ELD Test', birth_date: '1950-01-01', gender: 'X' },
      }));
      check(await avatar() === null);
    });
    const path = () => family + '/' + profile + '/' + randomUUID() + '.png';
    first = path();
    second = path();
    await test('A tải lên, gắn ảnh và đọc đúng PNG', async () => {
      objects.add(first);
      success(await upload(A, first, one));
      check(await set(first) === null && await avatar() === first);
      await read(A, first, one);
    });
    await test('C xem ảnh của mình', () => read(C, first, one));
    await test('B ngoài nhóm bị chặn', () => blocked(B, first, one));
    await test('B tham gia, chưa phân công bị chặn', async () => {
      caregiver = await join(B, 'caregiver');
      await blocked(B, first, one);
    });
    await test('B được giao và tải đúng ảnh', async () => {
      assigning = true;
      assignment = uuid(await rpc(A, 'assign_caregiver', { ...ids(), p_caregiver_member_id: caregiver }));
      assigning = false;
      await read(B, first, one);
    });
    for (const [label, token] of [['A', A], ['B', B], ['C', C]]) {
      await test(label + ' bị chặn Storage trực tiếp, transform và ký URL', async () => {
        await direct(token, first);
        await read(token, first, one);
      });
    }
    await test('A tải ảnh thứ hai, chưa gắn', async () => {
      objects.add(second);
      success(await upload(A, second, two));
      check(await listed(second));
      await read(A, first, one);
    });
    for (const [label, t] of [['B', B], ['C', C]]) {
      await test(label + ' bị chặn tải lên, ghi đè và đổi liên kết', async () => {
        const probe = path();
        objects.add(probe);
        denied(await upload(t, probe, two));
        check(!await listed(probe));
        objects.delete(probe);
        denied(await upload(t, first, two, 'PUT'), true);
        await read(A, first, one);
        for (const value of [second, null]) {
          const r = await call(t, 'set_elderly_avatar', { ...ids(), p_photo_path: value });
          check(r.status === 403 && r.json?.code === '42501', 'Không xác nhận được lỗi quyền RPC');
          check(await avatar() === first);
        }
      });
      await test(label + ' không xóa được ảnh', async () => {
        for (const [file, bytes] of [[first, one], [second, two]]) {
          const r = await remove(t, file);
          if (r.ok) check(Array.isArray(r.json) && !r.json.length);
          else denied(r, true);
          check(await listed(file));
          if (file === first) await read(A, file, bytes);
        }
        await read(t, first, one);
      });
    }
    await test('Không đăng nhập bị chặn', async () => {
      await blocked(null, first, one);
      denied(await download(null, first), true);
    });
    await test('A bị chặn đường dẫn sai', async () => {
      const bad = path().replace('/' + profile + '/', '/');
      objects.add(bad);
      denied(await upload(A, bad, one));
      objects.delete(bad);
    });
    await test('A thay ảnh, B và C tải đúng ảnh mới', async () => {
      check(await set(second) === first && await avatar() === second);
      await read(A, second, two);
      await read(B, second, two);
      await read(C, second, two);
      await erase(first);
    });
    await test('Thu hồi, JWT cũ của B mất quyền', async () => {
      await revoke();
        await diagnoseRevocation(second, two);
    });
    await test('A gỡ và xóa ảnh cuối', async () => {
      check(await avatar() === second);
      await detach();
      check(hidden(await edge(A)), 'Edge vẫn trả ảnh sau khi gỡ');
      await erase(second);
    });
  } catch {
    // Fail fast. Each cleanup step still runs independently.
  } finally {
    // A timed-out POST may have committed. Only recover this run's random group.
    if (creating) await clean('đối soát nhóm mới', async () => {
      const matches = (await families(A)).filter(r => r.family_name === name && r.role === 'owner');
      check(matches.length === 1, 'Chưa xác minh được kết quả tạo nhóm');
      family = uuid(matches[0].family_id);
    });
    if (family) {
      if (profile && objects.size) await clean('gỡ ảnh', detach);
      for (const file of objects) await clean('xóa object', () => erase(file, true));
      if (assigning) await clean('đối soát phân công', async () => {
        const list = await rpc(A, 'list_care_assignments', scope());
        const active = list.find(r => r.profile_id === profile &&
          r.caregiver_member_id === caregiver && !r.revoked_at);
        if (active) assignment = uuid(active.assignment_id);
      });
      if (assignment) await clean('thu hồi phân công', revoke);
      await clean('giải tán gia đình', async () => {
        await member(A, 'owner');
        await rpc(A, 'dissolve_family', scope());
        for (const t of sessions) check(!(await families(t)).some(r => r.family_id === family));
      });
    }
    for (const [i, token] of sessions.entries()) {
      await clean('đăng xuất ' + accounts[i].label, async () => {
        success(await request(token, '/auth/v1/logout?scope=local', 'POST'));
      });
    }
    process.off('SIGINT', interrupt);
    console.table(rows);
    if (family || failed) console.log('Tên nhóm thử để đối soát:', name);
    if (family) console.log('Giải tán không xóa lịch sử nhóm, lời mời, thành viên, hồ sơ và phân công.');
    if (objects.size) console.log('Chưa xác minh dọn ảnh:', [...objects].join(', '));
    if (failed) {
      console.log('Dừng ở lỗi đầu tiên. Các bước chưa chạy không được tính PASS. Kiểm tra các dòng Dọn.');
      process.exitCode = 1;
    }
  }
}

async function main() {
  try {
    check(/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url) && key?.startsWith('sb_publishable_'),
      'Cần SUPABASE_URL của Supabase Cloud và SUPABASE_PUBLISHABLE_KEY');
    console.log('Chỉ dùng tài khoản thử riêng. Lần chạy tạo dữ liệu thật và để lại lịch sử.');
    await run(await credentials());
  } catch (error) {
    console.log(error instanceof CheckError ? error.message : 'Không thể chạy kiểm thử');
    process.exitCode = 1;
  }
}
await main();
