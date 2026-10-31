import test from 'node:test';
import assert from 'node:assert';
import { health } from '../src/health.js';
test('health reports ok', () => assert.deepStrictEqual(health(), { ok: true }));
test('health has no extra fields', () => assert.strictEqual(Object.keys(health()).length, 1));
