'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { register } = require('../bank-plaid');

test('shared TD balance checks wait 15 minutes automatically and one minute manually', async () => {
  const routes = {};
  const app = { get() {}, post(path, handler) { routes[path] = handler; } };
  let time = Date.UTC(2026, 11, 17);
  const data = {
    revision: 0,
    connections: [{ id: 'td', institution: 'TD', environment: 'sandbox', accessToken: 'fake', itemId: 'item' }],
    accounts: ['6189', '3829'].map(mask => ({ mask, providerId: mask, connectionId: 'td', authorized: true }))
  };
  let calls = 0;
  register(app, {
    env: { PLAID_CLIENT_ID: 'test', PLAID_SECRET: 'test', BANK_DATA_ENCRYPTION_KEY: Buffer.alloc(32).toString('base64') },
    store: { read: () => data, write() {} },
    now: () => new Date(time),
    call: async (path, input) => {
      calls++;
      assert.equal(path, '/accounts/balance/get');
      assert.deepEqual(input.options.account_ids, ['6189', '3829']);
      return { item: { item_id: 'item' }, accounts: data.accounts.map(({ mask }, i) => ({
        account_id: mask, type: 'depository', subtype: 'checking',
        balances: { iso_currency_code: 'USD', available: calls + i }
      })) };
    }
  });
  async function check(delta, automatic = true) {
    time += delta;
    let result;
    await routes['/api/bank/balance']({
      billsosSession: { role: 'owner' }, body: { connectionId: 'td', automatic }
    }, { setHeader() {}, status() { return this; }, json(value) { result = value; } });
    return result;
  }
  assert.equal((await check(0)).changed, true);
  assert.equal((await check(899999)).changed, false);
  assert.equal(calls, 1);
  assert.equal((await check(1)).changed, true);
  assert.deepEqual(data.accounts.map(a => a.availableCents), [200, 300]);
  assert.equal((await check(59999, false)).code, 'WAIT');
  assert.equal((await check(1, false)).changed, true);
  assert.equal(calls, 3);
});
