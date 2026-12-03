// Reads the model's JSON answer as it streams (TKL-1228), so each card can go to the app the
// moment its object closes instead of after the whole page. It only watches the top-level
// `extractedText` string and the elements of the top-level `cards` array; the final answer is
// still parsed whole by draftPage, which stays the authority on what the page returned.

export interface AnswerScanner {
  /** Appends the next piece of the answer's text. Never throws. */
  feed: (text: string) => void;
  /** The top-level `extractedText`, once its closing quote has arrived. */
  readonly extractedText: string | undefined;
  /** Every element of the top-level `cards` array that has closed, in order. */
  readonly cards: unknown[];
}

const parseOr = (text: string): { ok: true; value: unknown } | { ok: false } => {
  try {
    return { ok: true, value: JSON.parse(text) };
  } catch {
    return { ok: false };
  }
};

export const createAnswerScanner = (): AnswerScanner => {
  let buffer = '';
  let pos = 0;
  const stack: string[] = [];
  let inString = false;
  let escaped = false;
  let stringStart = 0;
  let expectingKey = false;
  let key: string | undefined;
  let inCards = false;
  let elementStart = -1;
  let extractedText: string | undefined;
  const cards: unknown[] = [];

  const step = (ch: string, i: number) => {
    if (inString) {
      if (escaped) escaped = false;
      else if (ch === '\\') escaped = true;
      else if (ch === '"') {
        inString = false;
        if (stack.length === 1 && stack[0] === '{') {
          const parsed = parseOr(buffer.slice(stringStart, i + 1));
          if (!parsed.ok) return;
          if (expectingKey) key = parsed.value as string;
          else if (key === 'extractedText') extractedText = parsed.value as string;
        }
      }
      return;
    }
    switch (ch) {
      case '"':
        inString = true;
        stringStart = i;
        return;
      case '{':
      case '[':
        stack.push(ch);
        if (stack.length === 1) expectingKey = ch === '{';
        else if (stack.length === 2 && ch === '[' && stack[0] === '{' && key === 'cards' && !expectingKey) inCards = true;
        else if (stack.length === 3 && inCards && ch === '{') elementStart = i;
        return;
      case '}':
      case ']':
        if (!stack.length) return;
        stack.pop();
        if (stack.length === 2 && inCards && ch === '}' && elementStart >= 0) {
          const parsed = parseOr(buffer.slice(elementStart, i + 1));
          if (parsed.ok) cards.push(parsed.value);
          elementStart = -1;
        } else if (stack.length === 1 && inCards && ch === ']') {
          inCards = false;
        }
        return;
      case ':':
        if (stack.length === 1) expectingKey = false;
        return;
      case ',':
        if (stack.length === 1 && stack[0] === '{') expectingKey = true;
        return;
      default:
    }
  };

  return {
    feed(text: string) {
      buffer += text;
      for (; pos < buffer.length; pos += 1) step(buffer[pos], pos);
    },
    get extractedText() {
      return extractedText;
    },
    get cards() {
      return cards;
    },
  };
};
