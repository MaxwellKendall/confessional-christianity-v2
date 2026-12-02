'use client';

// Add a child, and Edit a child (rename, change catechism, remove with
// confirmation), as in the TKL-1191 prototype: a bottom sheet on a phone, a
// centred dialog on desktop.
import { useEffect, useRef, useState, type ReactNode } from 'react';

import {
  changedChildFields,
  nameError,
  type CatechismChild,
  type CatechismModel,
  type EditChildInput,
} from '@/lib/sync/catechism';
import { SYNC_PROGRAMS } from '@/lib/sync/programs';

import { CheckIcon } from './parts';

function Sheet({ label, onClose, children }: { label: string; onClose: () => void; children: ReactNode }) {
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);
  return (
    <div className="cw-scrim" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div className="cw-sheet" role="dialog" aria-modal="true" aria-label={label}>
        <div className="grab" />
        {children}
      </div>
    </div>
  );
}

const AGES: Record<string, string> = { WSC: 'ages 8–12', CFYC: 'for little ones, ages 4–8', WLC: 'ages 12 and up', HC: 'ages 10 and up' };

export interface AddChildValues {
  name: string;
  catechismId: string;
  startingQuestion: number;
}

export function AddChildSheet({
  model,
  initial,
  onSave,
  onClose,
}: {
  model: CatechismModel;
  initial?: Partial<AddChildValues>;
  onSave: (values: AddChildValues) => Promise<string | null>;
  onClose: () => void;
}) {
  const [name, setName] = useState(initial?.name ?? '');
  const [catechismId, setCatechismId] = useState(initial?.catechismId ?? 'WSC');
  const [start, setStart] = useState(String(initial?.startingQuestion ?? 1));
  const [error, setError] = useState<string | null>(initial?.name ? nameError(model, initial.name) : null);
  const [busy, setBusy] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => input.current?.focus(), []);
  const program = SYNC_PROGRAMS.find((p) => p.contentId === catechismId)!;

  const submit = async () => {
    const problem = nameError(model, name);
    if (problem) {
      setError(problem);
      return;
    }
    setBusy(true);
    const failed = await onSave({ name, catechismId, startingQuestion: Number(start) || 1 });
    setBusy(false);
    if (failed) setError(failed);
  };

  return (
    <Sheet label="Add a child" onClose={onClose}>
      <h2>Add a child</h2>
      <p className="cw-sub">They&apos;ll start on the question you choose. The app shows them after its next sync.</p>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <label className="cw-field">
          <span>Name</span>
          <input
            ref={input}
            value={name}
            placeholder="First name"
            autoComplete="off"
            maxLength={40}
            onChange={(e) => {
              setName(e.target.value);
              setError(null);
            }}
          />
          {error && <div className="e" role="alert">{error}</div>}
        </label>
        <div className="cw-field">
          <span>Catechism</span>
          <div className="cw-chooser" role="radiogroup" aria-label="Catechism">
            {SYNC_PROGRAMS.map((p) => (
              <button
                key={p.contentId}
                type="button"
                role="radio"
                aria-checked={p.contentId === catechismId}
                className={p.contentId === catechismId ? 'on' : ''}
                onClick={() => setCatechismId(p.contentId)}
              >
                <span>
                  {p.title}
                  <small>{p.total} questions · {AGES[p.contentId]}</small>
                </span>
                {p.contentId === catechismId && <CheckIcon />}
              </button>
            ))}
          </div>
        </div>
        <label className="cw-field">
          <span>Start at question (1–{program.total})</span>
          <input type="number" min={1} max={program.total} value={start} onChange={(e) => setStart(e.target.value)} />
        </label>
        <div style={{ marginTop: 20 }}>
          <button type="submit" className="cw-btn primary block" disabled={busy}>
            Add {name.trim() || 'child'}
          </button>
          <button type="button" className="cw-btn plain block" style={{ marginTop: 6 }} onClick={onClose}>
            Cancel
          </button>
        </div>
      </form>
    </Sheet>
  );
}

export function EditChildSheet({
  model,
  child,
  confirmRemove,
  onConfirmRemove,
  onSave,
  onRemove,
  onClose,
}: {
  model: CatechismModel;
  child: CatechismChild;
  confirmRemove: boolean;
  onConfirmRemove: (confirm: boolean) => void;
  /** Only the fields the person changed, so a save never overwrites a newer value from the app. */
  onSave: (changed: EditChildInput) => Promise<string | null>;
  onRemove: () => void;
  onClose: () => void;
}) {
  // What the form opened with: a save sends only what differs from it.
  const [opened] = useState(() => ({ name: child.name, catechismId: child.catechismId }));
  const [name, setName] = useState(child.name);
  const [catechismId, setCatechismId] = useState(child.catechismId);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // Only the child's owner can remove them (the server refuses a co-guardian), so only the owner sees Remove.
  if (confirmRemove && child.canRemove) {
    return (
      <Sheet label={`Remove ${child.name}?`} onClose={onClose}>
        <h2>Remove {child.name}?</h2>
        <p className="cw-sub">
          {child.name}&apos;s catechism progress and milestones are deleted from your account, on the web and in the app.
          This can&apos;t be undone.
        </p>
        <div style={{ marginTop: 20 }}>
          <button type="button" className="cw-btn danger block" onClick={onRemove}>
            Remove {child.name}
          </button>
          <button type="button" className="cw-btn quiet block" style={{ marginTop: 8 }} onClick={() => onConfirmRemove(false)}>
            Keep {child.name}
          </button>
        </div>
      </Sheet>
    );
  }

  const placeIn = (id: string) => {
    const track = child.tracks.get(id);
    if (id === child.catechismId) return child.finished ? 'Finished' : `Now on Q. ${child.currentQuestion}`;
    return track ? `Resumes at Q. ${track.currentQuestion}` : 'Starts at Q. 1';
  };

  const submit = async () => {
    const problem = nameError(model, name, child.id);
    if (problem) {
      setError(problem);
      return;
    }
    setBusy(true);
    const failed = await onSave(changedChildFields(opened, { name, catechismId }));
    setBusy(false);
    if (failed) setError(failed);
  };

  return (
    <Sheet label={`Edit ${child.name}`} onClose={onClose}>
      <h2>Edit {child.name}</h2>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <label className="cw-field">
          <span>Name</span>
          <input
            value={name}
            maxLength={40}
            autoComplete="off"
            onChange={(e) => {
              setName(e.target.value);
              setError(null);
            }}
          />
          {error && <div className="e" role="alert">{error}</div>}
        </label>
        <div className="cw-field">
          <span>Catechism</span>
          <div className="cw-chooser" role="radiogroup" aria-label="Catechism">
            {SYNC_PROGRAMS.map((p) => (
              <button
                key={p.contentId}
                type="button"
                role="radio"
                aria-checked={p.contentId === catechismId}
                className={p.contentId === catechismId ? 'on' : ''}
                onClick={() => setCatechismId(p.contentId)}
              >
                <span>
                  {p.title}
                  <small>{placeIn(p.contentId)}</small>
                </span>
                {p.contentId === catechismId && <CheckIcon />}
              </button>
            ))}
          </div>
        </div>
        <div style={{ marginTop: 20 }}>
          <button type="submit" className="cw-btn primary block" disabled={busy}>Save</button>
          {child.canRemove && (
            <button type="button" className="cw-btn danger block" style={{ marginTop: 10 }} onClick={() => onConfirmRemove(true)}>
              Remove {child.name}
            </button>
          )}
        </div>
      </form>
    </Sheet>
  );
}
