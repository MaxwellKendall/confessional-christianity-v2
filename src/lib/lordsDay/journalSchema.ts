// The journal's part of the cards call's schema and prompt (TKL-1058). Kept apart from
// journal.ts so cards.ts can import it without an import cycle.

/** The 33 chapter heads of the Westminster Confession of Faith; a topic is its 1-based chapter number. */
export const WCF_CHAPTERS = [
  'Of the Holy Scripture',
  'Of God, and of the Holy Trinity',
  "Of God's Eternal Decree",
  'Of Creation',
  'Of Providence',
  'Of the Fall of Man, of Sin, and of the Punishment Thereof',
  "Of God's Covenant with Man",
  'Of Christ the Mediator',
  'Of Free Will',
  'Of Effectual Calling',
  'Of Justification',
  'Of Adoption',
  'Of Sanctification',
  'Of Saving Faith',
  'Of Repentance unto Life',
  'Of Good Works',
  'Of the Perseverance of the Saints',
  'Of the Assurance of Grace and Salvation',
  'Of the Law of God',
  'Of Christian Liberty, and Liberty of Conscience',
  'Of Religious Worship and the Sabbath Day',
  'Of Lawful Oaths and Vows',
  'Of the Civil Magistrate',
  'Of Marriage and Divorce',
  'Of the Church',
  'Of the Communion of Saints',
  'Of the Sacraments',
  'Of Baptism',
  "Of the Lord's Supper",
  'Of Church Censures',
  'Of Synods and Councils',
  'Of the State of Men after Death, and of the Resurrection of the Dead',
  'Of the Last Judgment',
] as const;

export const JOURNAL_SCHEMA = {
  type: 'object',
  description: 'For the sermon journal. Written after the cards.',
  properties: {
    topics: {
      type: 'array',
      description:
        'Up to 5 Westminster Confession of Faith chapter numbers (1-33) whose doctrine the notes actually teach, most central first. Empty if none clearly applies.',
      items: { type: 'integer' },
    },
    fairCopy: {
      type: 'string',
      description:
        'The notes set in type: the same words in the same order, laid out with "# " for a heading, "- " for a point and "> " for a quoted line.',
    },
  },
};

export const JOURNAL_INSTRUCTIONS = `- journal, written last:
  - topics: up to five chapters of the Westminster Confession of Faith (by number) whose doctrine these notes teach, most central first. Leave it empty when none clearly applies. Chapters: ${WCF_CHAPTERS.map((title, i) => `${i + 1} ${title}`).join('; ')}.
  - fairCopy: the notes set in type, as a clean copy of the page. Keep the writer's words and their order; you may spell out an abbreviation, but add nothing and leave nothing out. Use "# " for a heading line, "- " for each point and "> " for a line the notes quote. Mark an unreadable word as [?].`;

