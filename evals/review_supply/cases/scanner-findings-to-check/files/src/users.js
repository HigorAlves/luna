import { table } from 'report-kit';
import { padEnd } from 'text-pad';

import { query } from './db.js';

/** The user with this id, or null. */
export function getUser(id) {
  const [user] = query('SELECT id, name, email FROM users WHERE id = ?', [id]);
  return user ?? null;
}

/** Every user as a text table, for the weekly report. A user writes the name, and it has no length limit. */
export function userReport() {
  return table(query('SELECT id, name FROM users ORDER BY name').map((user) => ({ id: user.id, name: padEnd(user.name, 40) })));
}
