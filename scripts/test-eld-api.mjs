// Node 22. Run only with three dedicated test accounts on the intended project.
import { emitKeypressEvents } from 'node:readline';
import { stdin, stdout } from 'node:process';
import { randomUUID } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';

const url = process.env.SUPABASE_URL?.trim().replace(/\/$/, '');
const key = process.env.SUPABASE_PUBLISHABLE_KEY?.trim();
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

async function request(token, path, method = 'GET', data) {
  const headers = { apikey: key };
  if (token) headers.Authorization = 'Bearer ' + token;
  if (data !== undefined) headers['Content-Type'] = 'application/json';
  try {
    const response = await fetch(url + path, {
      method, headers, body: JSON.stringify(data),
      signal: AbortSignal.timeout(15000), redirect: 'error',
    });
    const bytes = Buffer.from(await response.arrayBuffer());
    let json;
    if (bytes.length) {
      try { json = JSON.parse(bytes.toString()); } catch { /* Never print raw responses. */ }
    }
    return { ok: response.ok, status: response.status, bytes, json };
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
async function rpc(t, name, args) {
  const r = await call(t, name, args);
  check(r.ok, name + ' · HTTP ' + r.status);
  return success(r);
}

function permission(r) {
  check(r.status === 403 && r.json?.code === '42501', 'Cần lỗi quyền 42501 · HTTP ' + r.status);
}
const scope = f => ({ p_family_id: f.id });
const ids = f => ({ ...scope(f), p_profile_id: f.profile });
const member = f => ({ ...scope(f), p_member_id: f.elderly });
const get = (t, f) => rpc(t, 'get_elderly_profile', ids(f));
const details = (t, f) => rpc(t, 'get_elderly_details', ids(f));
const list = (t, f) => rpc(t, 'list_elderly_profiles', scope(f));
const unprofiled = f => rpc(f.owner, 'list_unprofiled_elderly', scope(f));
const families = t => rpc(t, 'list_my_families');
const active = async f => (await rpc(f.owner, 'list_care_assignments', scope(f)))
  .filter(row => row.revoked_at === null);

async function verifyMember(t, f, role) {
  const row = (await families(t)).find(item => item.family_id === f.id);
  check(row?.family_name === f.name && row.role === role, 'Sai nhóm hoặc vai trò');
  return uuid(row.member_id);
}
async function join(f, t, role) {
  const [invite] = await rpc(f.owner, 'create_family_invitation', { ...scope(f), p_role: role });
  check(/^\d{6}$/.test(invite?.code));
  const args = { p_code: invite.code };
  const preview = await rpc(t, 'preview_family_invitation', args);
  check(preview?.role === role && preview.family_name === f.name);
  check(!(await families(t)).some(row => row.family_id === f.id));
  check(await rpc(t, 'accept_family_invitation', args) === f.id);
  return verifyMember(t, f, role);
}

async function invisible(t, f) {
  check(await get(t, f) === null && await details(t, f) === null);
  check(isDeepStrictEqual(await list(t, f), []));
}
async function readOnly(t, f) {
  const before = await get(f.owner, f);
  const items = await details(f.owner, f);
  check(before?.id === f.profile && isDeepStrictEqual(await get(t, f), before));
  check(items?.conditions.length === 1 && isDeepStrictEqual(await details(t, f), items));
  check((await list(t, f)).some(row => row.id === f.profile));
  for (const [name, args] of [
    ['update_elderly_profile', { p_patch: { full_name: 'Denied' } }],
    ['archive_elderly_profile', {}],
    ['save_elderly_item', { p_kind: 'condition', p_data: { name: 'Denied' } }],
    ['archive_elderly_item', { p_kind: 'allergy', p_item_id: items.allergies[0].id }],
    ['save_emergency_contact', { p_contact_id: items.contacts[0].id, p_data: { phone: '0123' } }],
  ]) permission(await call(t, name, { ...ids(f), ...args }));
  check(isDeepStrictEqual(await get(f.owner, f), before));
  check(isDeepStrictEqual(await details(f.owner, f), items));
}

async function run(accounts) {
  const rows = [], sessions = [], created = [];
  let A, B, C, step, failed = false, interrupted = false;
  let source, target, caregiver, assignment, consent, identity, original;
  const existing = new Set();
  const runId = randomUUID();
  const interrupt = () => { interrupted = true; };
  process.on('SIGINT', interrupt);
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

  async function create(owner, tag) {
    const f = { owner, name: 'ELD-' + tag + '-' + runId };
    created.push(f);
    f.id = uuid(await rpc(owner, 'create_family', { p_name: f.name }));
    check(!existing.has(f.id), 'Trùng nhóm đã tồn tại');
    await verifyMember(owner, f, 'owner');
    return f;
  }
  const profileData = { full_name: 'ELD Test', gender: 'X', birth_date: '1950-02-01',
    blood_type: 'A', height_cm: 160, weight_kg: 55, health_notes: 'Initial' };
  const privateFields = { address: 'Fixture', phone: '01234' };
  const archive = (kind, id) => rpc(A, 'archive_elderly_item',
    { ...ids(source), p_kind: kind, p_item_id: id });
  const preview = () => rpc(C, 'preview_elderly_transfer', scope(target));
  const pending = () => rpc(B, 'pending_elderly_transfer', member(target));
  const decision = (version, approve) => ({ ...scope(target), p_version: version, p_approve: approve });
  const decide = async (version, approve) =>
    uuid(await rpc(C, 'decide_elderly_transfer', decision(version, approve)));
  const receipt = id => ({ ...member(target), p_consent_id: id });
  const revoke = () => rpc(C, 'revoke_elderly_transfer', { ...scope(target), p_consent_id: consent });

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
        if (label === 'C') identity = r.json.user.id;
      }
      [A, B, C] = sessions;
      check(users.size === 3 && new Set(sessions).size === 3, 'Cần ba tài khoản riêng');
      for (const t of [A, B]) {
        for (const row of await families(t)) {
          check(['owner','caregiver'].includes(row.role), 'A hoặc B đang là elderly');
          existing.add(uuid(row.family_id));
        }
      }
      check(!(await families(C)).length, 'C đã thuộc gia đình');
    });

    await test('Tạo hai nhóm, mời B và C, kiểm tra hồ sơ chờ', async () => {
      source = await create(A, 'S');
      target = await create(B, 'D');
      caregiver = await join(source, B, 'caregiver');
      source.elderly = await join(source, C, 'elderly');
      const waiting = await unprofiled(source);
      check(waiting.length === 1 && waiting[0].member_id === source.elderly);
      permission(await call(B, 'list_unprofiled_elderly', scope(source)));
    });
    await test('A tạo, xem danh sách và chi tiết', async () => {
      source.profile = uuid(await rpc(A, 'create_elderly_profile',
        { ...member(source), p_data: { ...profileData, ...privateFields } }));
      check((await unprofiled(source)).length === 0);
      const profiles = await list(A, source);
      check(profiles.length === 1 && profiles[0].id === source.profile);
      const data = await get(A, source);
      check(data.member_id === source.elderly && data.full_name === profileData.full_name);
    });
    await test('A sửa, lưu trữ và khôi phục', async () => {
      profileData.health_notes = 'Updated';
      await rpc(A, 'update_elderly_profile', { ...ids(source), p_patch: { health_notes: 'Updated' } });
      check((await get(A, source)).health_notes === 'Updated');
      await rpc(A, 'archive_elderly_profile', ids(source));
      check((await get(A, source)).archived_at && !(await unprofiled(source)).length);
      await invisible(C, source);
      await rpc(A, 'restore_elderly_profile', ids(source));
      check((await get(C, source)).archived_at === null);
    });
    for (const [kind, field] of [['condition','conditions'], ['allergy','allergies']]) {
      await test('Thêm, sửa, lưu trữ ' + (kind === 'condition' ? 'bệnh nền' : 'dị ứng'), async () => {
        const save = async (name, id) => uuid(await rpc(A, 'save_elderly_item', {
          ...ids(source), p_kind: kind, p_item_id: id, p_data: { name, notes: 'Fixture' },
        }));
        const id = await save('Initial');
        check(await save(kind, id) === id);
        const hidden = await save('Archived');
        check((await details(A, source))[field].length === 2);
        await archive(kind, hidden);
        const items = (await details(A, source))[field];
        check(items.length === 1 && items[0].id === id && items[0].name === kind);
      });
    }
    await test('Liên hệ, đổi liên hệ chính và xóa mềm', async () => {
      const save = async (phone, id) => uuid(await rpc(A, 'save_emergency_contact', {
        ...ids(source), p_contact_id: id, p_data: { full_name: 'Fixture', relationship: 'Test', phone },
      }));
      const first = await save('0123'), second = await save('0456');
      check(await save('0789', second) === second);
      const contacts = async () => (await details(A, source)).contacts;
      check((await contacts())[0].id === first);
      await rpc(A, 'set_primary_emergency_contact', { ...ids(source), p_contact_id: second });
      const [main, other] = await contacts();
      check(main.id === second && main.phone === '0789' && main.is_primary && !other.is_primary);
      await archive('contact', second);
      original = await details(A, source);
      check(original.contacts.length === 1 && original.contacts[0].id === first && original.contacts[0].is_primary);
    });
    await test('B chưa được phân công không thể đọc', () => invisible(B, source));
    await test('B được phân công chỉ được đọc', async () => {
      assignment = uuid(await rpc(A, 'assign_caregiver',
        { ...ids(source), p_caregiver_member_id: caregiver }));
      check((await active(source)).some(r => r.assignment_id === assignment));
      await readOnly(B, source);
    });
    await test('C chỉ xem hồ sơ của mình', () => readOnly(C, source));
    await test('B mất quyền ngay sau thu hồi', async () => {
      await rpc(A, 'revoke_care_assignment', { ...scope(source), p_assignment_id: assignment });
      check(!(await active(source)).length);
      await invisible(B, source);
      check((await get(A, source)).id === source.profile);
    });
    await test('C rời nguồn, vào đích, khóa hồ sơ cũ', async () => {
      await rpc(C, 'leave_family', scope(source));
      check(!(await families(C)).length);
      await invisible(A, source);
      target.elderly = await join(target, C, 'elderly');
      check((await unprofiled(target))[0]?.member_id === target.elderly);
      check(await pending() === null && await rpc(B, 'preview_elderly_transfer', scope(target)) === null);
    });

    function verifyData(data, expected) {
      check(data && Object.entries(expected).every(([k,v]) => data[k] === v), 'Sai dữ liệu hồ sơ');
    }
    function verifyChildren(data, copied) {
      for (const field of ['conditions','allergies']) {
        const [entry] = data[field];
        const old = original[field][0];
        check(data[field].length === 1 && entry.name === old.name && entry.notes === old.notes);
        if (copied) check(uuid(entry.id) !== old.id);
      }
    }
    async function version() {
      const data = await preview();
      verifyData(data, profileData);
      verifyChildren(data, false);
      const allowed = [...Object.keys(profileData), 'conditions','allergies','version','consent_id'];
      check(Object.keys(data).every(k => allowed.includes(k)));
      check(/^[a-f0-9]{64}$/.test(data.version));
      return data.version;
    }
    async function stale(v, id) {
      check(await pending() === null);
      permission(await call(C, 'decide_elderly_transfer', decision(v, true)));
      permission(await call(B, 'accept_elderly_transfer', receipt(id)));
      check(await pending() === null && !(await list(B, target)).length);
    }
    let previous;
    await test('Xem trước, từ chối và chặn phiên bản cũ', async () => {
      previous = await version();
      permission(await call(B, 'decide_elderly_transfer', decision(previous, true)));
      const declined = await decide(previous, false);
      await stale(previous, declined);
    });
    await test('Đồng ý, thu hồi và chặn phát lại', async () => {
      const v = await version();
      check(v !== previous);
      consent = await decide(v, true);
      check(await pending() === consent && (await preview()).consent_id === consent);
      await revoke();
      await stale(v, consent);
      previous = v;
    });
    await test('Đồng ý lại, tiếp nhận đúng một lần', async () => {
      const v = await version();
      check(v !== previous);
      consent = await decide(v, true);
      check(await pending() === consent);
      target.profile = uuid(await rpc(B, 'accept_elderly_transfer', receipt(consent)));
      check(target.profile !== source.profile && await pending() === null && await preview() === null);
      permission(await call(B, 'accept_elderly_transfer', receipt(consent)));
      check((await list(B, target)).length === 1 && !(await unprofiled(target)).length);
    });
    await test('Đối soát dữ liệu chuyển và dữ liệu loại trừ', async () => {
      const data = await get(B, target);
      verifyData(data, { ...profileData, id: target.profile, member_id: target.elderly,
        address: null, phone: null, archived_at: null });
      check(isDeepStrictEqual(await get(C, target), data));
      check(await rpc(B, 'get_elderly_avatar', ids(target)) === null);
      const items = await details(B, target);
      verifyChildren(items, true);
      check(!items.contacts.length && !(await active(target)).length);
      await invisible(A, target);
    });

    // Probe only known rows. A schema-cache miss or a generic 403 is not a permission result.
    for (const [table, column, value] of [
      ['elderly_profiles','user_id',identity],
      ['elderly_family_profiles','id',target.profile],
      ['elderly_conditions','id',original.conditions[0].id],
      ['elderly_allergies','id',original.allergies[0].id],
      ['emergency_contacts','id',original.contacts[0].id],
      ['care_assignments','id',assignment],
      ['elderly_transfer_consents','id',consent],
    ]) {
      await test('Chặn đọc trực tiếp · ' + table, async () => {
        for (const t of sessions) {
          const r = await request(t, '/rest/v1/' + table + '?select=' + column + '&' + column + '=eq.' + uuid(value));
          if (r.status === 200) check(isDeepStrictEqual(r.json, []), 'Lộ dữ liệu qua bảng');
          else permission(r);
        }
      });
    }
  } catch {
    // test() recorded the failing step. Do not continue with dependent operations.
    if (!failed) report(false, new CheckError('Không thể hoàn tất'));
  } finally {
    for (const f of created.reverse()) {
      await clean('giải tán ' + f.name.slice(0, 5), async () => {
        const mine = await families(f.owner);
        const matches = mine.filter(r => r.role === 'owner' && r.family_name === f.name);
        check(matches.length === 1, 'Chưa xác minh được nhóm thử');
        // Recover a timed-out creation by its per-run name, never a supplied family ID.
        const id = uuid(matches[0].family_id);
        check((!f.id || f.id === id) && !existing.has(id), 'Không thể xác minh nhóm mới');
        await rpc(f.owner, 'dissolve_family', { p_family_id: id });
        for (const t of sessions) check(!(await families(t)).some(r => r.family_id === id));
      });
    }
    for (const [i, token] of sessions.entries()) {
      await clean('đăng xuất ' + accounts[i].label, async () => {
        success(await request(token, '/auth/v1/logout?scope=local', 'POST'));
      });
    }
    process.off('SIGINT', interrupt);
    console.table(rows);
    if (created.length) console.log('Giải tán giữ lịch sử thành viên, hồ sơ, mục sức khỏe, liên hệ, quyết định, lời mời và phân công.');
    if (failed) console.log('Mã lần chạy để đối soát:', runId);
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
