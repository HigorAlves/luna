/** One comment on an issue, oldest first in `JiraIssue.comments`. */
export interface JiraComment {
  /** Jira's id of the comment; absent when the adapter did not read it. */
  id?: string;
  author: string;
  /** The author's account id; null when Jira left it out. */
  authorId: string | null;
  /** Set by the machine when the comment was posted with its own site token (`markMine`): its earlier answer, not a person's. */
  mine?: boolean;
  /** The body as markdown. */
  text: string;
  created: string;
}

/** One entry of Jira's own history of an issue (`expand=changelog`): who changed which fields, when. */
export interface JiraChange {
  at: string;
  author: string;
  authorId: string | null;
  items: Array<{ field: string; from: string | null; to: string | null }>;
}

/** An issue as the machine reads it; `description` and the comments are markdown. */
export interface JiraIssue {
  key: string;
  url: string;
  summary: string;
  description: string;
  status: string | null;
  /** Jira's status category key: `new`, `indeterminate` or `done`. */
  statusCategory: string | null;
  issueType: string | null;
  /** Where its type stands in the site's hierarchy: 1 an epic, 0 a story, -1 a sub-task; absent when the adapter did not read it. */
  level?: number;
  /** The key of what it goes under; absent when it goes under nothing, or on a search's rows. */
  parent?: string;
  priority: string | null;
  /** `YYYY-MM-DD` as Jira stores it; the machine reads it as a date. */
  dueAt: string | null;
  labels: string[];
  /** Jira's `updated` stamp, so intake can tell an issue that moved since it last asked. */
  updated: string | null;
  /** Who filed it; absent when the adapter did not read it. */
  reporter?: { id: string; name?: string } | null;
  /** Who it is assigned to; absent when the adapter did not read it, null when nobody. */
  assignee?: { id: string; name?: string } | null;
  /** Its components' names. */
  components?: string[];
  comments: JiraComment[];
  /** How many comments Jira says it has (`comment.total`); absent when the adapter did not read it. */
  commentCount?: number;
  /** Its history, oldest first, from a read with `expand=changelog`; absent on a search's rows. */
  changes?: JiraChange[];
}

/** The parts of an issue that an edit can write. `description` is the description field alone: `JiraIssue.description` also holds the rich-text custom fields. */
export interface JiraText {
  summary: string;
  /** Markdown. A picture or a file stands in it as "(attachment)". */
  description: string;
  labels: string[];
  priority: string | null;
  /** The description's pictures and files in Jira's own form: an edit puts them back. */
  media: readonly unknown[];
  /** The kinds of block the description holds that markdown cannot (`panel`, `mention`): an edit keeps their words and loses their form. */
  loses: string[];
}

/** A kind of link between two issues, with its words in each direction. */
export interface JiraLinkType {
  id: string;
  name: string;
  inward: string;
  outward: string;
}

/** A field of a transition's screen, of an issue type's create form, or of the site. */
export interface JiraField {
  id: string;
  name: string;
  required: boolean;
  /** Jira fills it in when it is left out. */
  hasDefault: boolean;
  /** Jira's schema type (`string`, `option`, `array`, `user`, …) and, for an array, its items' type. */
  type: string;
  items: string | null;
  /** The custom type's key (`…:textarea`); null for a system field. */
  custom: string | null;
  /** The values it may take; null for a free one. */
  allowed: Array<{ id: string; name: string }> | null;
}
