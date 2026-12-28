import { hook } from './hook.js';
import { what } from './what.js';
import { jira } from './jira.js';
import { discuss } from './discuss.js';
import { decide } from './decide.js';
import { factory } from './factory.js';
import { notch } from './notch.js';
import { pull } from './pull.js';
import { terminal } from './terminal.js';
import { start } from './start.js';
import { end } from './end.js';

/** A scene for each id in timeline.json: it gets the stage and the times of its words, and says what moves when. */
export const SCENES = { hook, what, jira, discuss, decide, factory, notch, pull, terminal, start, end };
