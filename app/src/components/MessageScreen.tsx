import type { ReactNode } from 'react';
import { AppHeader } from './AppHeader';

interface MessageScreenProps {
  title: string;
  children?: ReactNode;
  onRetry?: () => void;
}

/** Signed-in screen that only shows a title, an optional message, and a retry. */
export function MessageScreen({ title, children, onRetry }: MessageScreenProps) {
  return (
    <>
      <AppHeader />
      <main className="container">
        <h1>{title}</h1>
        {children && <p>{children}</p>}
        {onRetry && (
          <button type="button" className="btn" onClick={onRetry}>
            Volver a intentar
          </button>
        )}
      </main>
    </>
  );
}
