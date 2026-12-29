// Node 22: node scripts/test-fam-rls.mjs
import { emitKeypressEvents } from 'node:readline';
import { stdin, stdout } from 'node:process';

const url = (process.env.SUPABASE_URL ?? '').trim().replace(/\/$/, '');
const key = process.env.SUPABASE_PUBLISHABLE_KEY ?? '';
const sessions = [];
const results = [];
const uuid = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i;
const invalid = 'Phản hồi không hợp lệ';
class CheckError extends Error {}

function record(name, ok, detail) {
  results.push({ 'Kiểm tra': name, 'Kết quả': ok ? 'PASS' : 'FAIL', 'Diễn giải': detail });
}
function reason(error) {
  return error instanceof CheckError ? error.message : 'Không thể hoàn tất kiểm tra';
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
    for (const label of ['B', 'C']) {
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

async function request(path, token, body) {
  const headers = { apikey: key };
  if (token) headers.Authorization = 'Bearer ' + token;
  if (body) headers['Content-Type'] = 'application/json';
  const logout = path.startsWith('/auth/v1/logout');
  let response, text;
  try {
    response = await fetch(url + path, {
      method: body || logout ? 'POST' : 'GET',
      headers, body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(15000), redirect: 'error',
    });
    text = await response.text();
  } catch {
    throw new CheckError('Lỗi mạng hoặc quá thời gian');
  }
  const status = response.status;
  if (!response.ok) {
    const message = status === 429 ? 'Quá nhiều yêu cầu'
      : status === 401 || (body && status === 400) ? 'Lỗi xác thực'
      : status === 403 ? 'Lỗi quyền truy cập' : 'Lỗi dịch vụ';
    let detail = '';
    if (body) {
      // Only show a machine-readable error identifier, never the response body.
      try {
        const data = JSON.parse(text);
        const code = data.error_code ?? data.error ?? data.code;
        if (typeof code === 'string' && /^(?!sb_)[a-z][a-z0-9_]{1,63}$/.test(code)) {
          detail = ' · Supabase ' + code;
        }
      } catch { /* Keep the HTTP status for non-JSON responses. */ }
    }
    throw new CheckError(message + ' (HTTP ' + status + ')' + detail);
  }
  if (logout) return;
  if (status !== 200) throw new CheckError('Phản hồi không đầy đủ');
  try { return JSON.parse(text); } catch { throw new CheckError(invalid); }
}

async function login({ label, email, password }) {
  const data = await request('/auth/v1/token?grant_type=password', null, { email, password });
  if (typeof data?.access_token !== 'string' || !data.access_token) throw new CheckError(invalid);
  const session = { label, token: data.access_token, user: data.user?.id };
  sessions.push(session);
  if (!uuid.test(session.user)) throw new CheckError(invalid);
  return session;
}

async function rows(session, path) {
  const data = await request('/rest/v1/' + path, session.token);
  if (!Array.isArray(data)) throw new CheckError(invalid);
  return data;
}

async function run() {
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url) || !/^sb_publishable_[\w-]+$/.test(key)) {
    throw new CheckError('Kiểm tra URL Supabase Cloud và Publishable Key');
  }
  const accounts = await credentials();
  for (const account of accounts) {
    try {
      await login(account);
    } catch (error) {
      record('Đăng nhập ' + account.label, false, reason(error));
      return;
    }
  }
  const [b, c] = sessions;
  if (b.user === c.user || b.token === c.token) throw new CheckError('Cần hai tài khoản khác nhau');
  record('Đăng nhập B và C', true, 'Hai tài khoản riêng biệt');

  const mine = 'rpc/list_my_families?select=family_id,family_name,member_id';
  const list = await rows(b, mine);
  const matches = list.filter(row => row?.family_name === 'Gia đình CareNest');
  if (!matches.length) throw new CheckError('B không thấy gia đình CareNest');
  if (matches.length !== 1) throw new CheckError('B có nhiều gia đình trùng tên CareNest');
  const { family_id: id, member_id: member } = matches[0];
  if (!uuid.test(id) || !uuid.test(member)) throw new CheckError(invalid);
  record('B · list_my_families', true, 'Tìm thấy đúng một gia đình CareNest');

  const checks = [
    ['families', 'families?select=id&id=eq.' + id,
      data => data.length === 1 && data[0]?.id === id],
    ['family_members', 'family_members?select=id,family_id&family_id=eq.' + id,
      data => data.every(r => r?.family_id === id && uuid.test(r.id)) && data.some(r => r.id === member)],
    ['list_family_members', 'rpc/list_family_members?p_family_id=' + id + '&select=member_id',
      data => data.every(r => uuid.test(r?.member_id)) && data.some(r => r.member_id === member)],
  ];
  for (const session of [b, c]) {
    for (const [name, path, verify] of checks) {
      const title = session.label + ' · ' + name;
      try {
        const data = await rows(session, path);
        const ok = session === b ? verify(data) : data.length === 0;
        const detail = session === b
          ? ok ? 'Đọc đúng dữ liệu' : data.length ? 'Dữ liệu không khớp' : 'Kết quả rỗng bất thường'
          : ok ? 'Không có dòng nào' : 'C đọc được dữ liệu CareNest';
        record(title, ok, detail);
      } catch (error) { record(title, false, reason(error)); }
    }
  }
  // C may legitimately belong to other families. Filter by B's ID on the server.
  const other = await rows(c, mine + '&family_id=eq.' + id);
  record('C · list_my_families', !other.length,
    other.length ? 'C thấy gia đình CareNest' : 'Không thấy gia đình CareNest');
}

try {
  await run();
} catch (error) {
  record('Kiểm tra chưa hoàn tất', false, reason(error));
} finally {
  for (const { label, token } of sessions) {
    try {
      await request('/auth/v1/logout?scope=local', token);
      record('Đăng xuất ' + label, true, 'Đã đăng xuất phiên kiểm thử');
    } catch (error) { record('Đăng xuất ' + label, false, reason(error)); }
  }
  console.table(results);
  if (results.some(row => row['Kết quả'] === 'FAIL')) process.exitCode = 1;
}
