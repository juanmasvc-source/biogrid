import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import type QrScanner from 'qr-scanner';
import { cameraErrorMessage, canSubmitCode } from './qrRules';

type Camera = 'off' | 'explaining' | 'starting' | 'on';

/**
 * Collects an accepted pickup by its bin QR. The camera is only opened after
 * the recycler reads why, frames are decoded in memory and never stored, and
 * the camera is switched off after a read, on cancel, when the app is hidden,
 * or when the card leaves the screen.
 */
export function QrPickupCard({
  busy,
  onCollect,
}: {
  busy: boolean;
  onCollect: (qrText: string) => Promise<boolean>;
}) {
  const [camera, setCamera] = useState<Camera>('off');
  const [cameraError, setCameraError] = useState<string | null>(null);
  const [typed, setTyped] = useState('');

  const videoRef = useRef<HTMLVideoElement>(null);
  const scannerRef = useRef<QrScanner | null>(null);
  /** Set by the first read of a camera session, so later frames are ignored. */
  const readDone = useRef(false);
  const onCollectRef = useRef(onCollect);
  useEffect(() => {
    onCollectRef.current = onCollect;
  }, [onCollect]);

  const stopCamera = useCallback(() => {
    scannerRef.current?.destroy();
    scannerRef.current = null;
    setCamera((current) => (current === 'starting' || current === 'on' ? 'off' : current));
  }, []);

  const submit = useCallback(
    async (qrText: string) => {
      stopCamera();
      const done = await onCollectRef.current(qrText);
      if (done) setTyped('');
    },
    [stopCamera],
  );

  // Open the camera once the video element is on screen.
  useEffect(() => {
    if (camera !== 'starting') return;
    let cancelled = false;
    readDone.current = false;
    void (async () => {
      try {
        // Loaded on demand: the decoder is only needed when scanning.
        const { default: Scanner } = await import('qr-scanner');
        if (cancelled || !videoRef.current) return;
        const scanner = new Scanner(
          videoRef.current,
          (result) => {
            if (readDone.current) return;
            readDone.current = true;
            void submit(result.data);
          },
          {
            returnDetailedScanResult: true,
            preferredCamera: 'environment',
            highlightScanRegion: true,
            maxScansPerSecond: 5,
          },
        );
        scannerRef.current = scanner;
        await scanner.start();
        if (cancelled) return;
        setCamera((current) => (current === 'starting' ? 'on' : current));
      } catch (error) {
        if (cancelled) return;
        stopCamera();
        setCameraError(cameraErrorMessage(error));
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [camera, submit, stopCamera]);

  // Switch the camera off when the app goes to the background.
  useEffect(() => {
    if (camera !== 'starting' && camera !== 'on') return;
    const onVisibility = () => {
      if (document.hidden) stopCamera();
    };
    document.addEventListener('visibilitychange', onVisibility);
    return () => document.removeEventListener('visibilitychange', onVisibility);
  }, [camera, stopCamera]);

  // Switch the camera off when the card leaves the screen.
  useEffect(
    () => () => {
      scannerRef.current?.destroy();
      scannerRef.current = null;
    },
    [],
  );

  function onTypedSubmit(event: FormEvent) {
    event.preventDefault();
    if (!busy && canSubmitCode(typed)) void submit(typed);
  }

  const cameraActive = camera === 'starting' || camera === 'on';

  return (
    <section className="card" aria-label="Recoger con QR" aria-busy={busy}>
      <h2>Recoger con QR</h2>
      <p>Cuando tengas el contenedor, escanea su código QR para registrar la recolección.</p>

      {camera === 'off' && (
        <button
          type="button"
          className="btn btn-block"
          disabled={busy}
          onClick={() => {
            setCameraError(null);
            setCamera('explaining');
          }}
        >
          Escanear código QR
        </button>
      )}

      {camera === 'explaining' && (
        <div className="privacy">
          <p>Usamos la cámara solo para leer el código QR del contenedor:</p>
          <ul>
            <li>No guardamos fotos ni video.</li>
            <li>La cámara se apaga al leer el código o al salir de esta pantalla.</li>
          </ul>
          <p>Tu navegador te pedirá permiso para usar la cámara.</p>
          <div className="offer-actions">
            <button
              type="button"
              className="btn btn-block"
              disabled={busy}
              onClick={() => setCamera('starting')}
            >
              Abrir la cámara
            </button>
            <button
              type="button"
              className="btn btn-block btn-outline"
              onClick={() => setCamera('off')}
            >
              Ahora no
            </button>
          </div>
        </div>
      )}

      <div className="qr-video" hidden={!cameraActive}>
        <video ref={videoRef} muted playsInline aria-label="Vista de la cámara" />
      </div>
      {cameraActive && (
        <>
          <p className="hint" role="status">
            {camera === 'starting' ? 'Abriendo la cámara…' : 'Apunta al código QR del contenedor.'}
          </p>
          <button type="button" className="btn btn-block btn-outline" onClick={stopCamera}>
            Cancelar
          </button>
        </>
      )}

      {cameraError && (
        <p role="alert" className="notice err">
          {cameraError}
        </p>
      )}

      <form className="form" onSubmit={onTypedSubmit}>
        <label htmlFor="qr-typed" className="field-label">
          ¿No puedes escanear? Escribe el código
        </label>
        <input
          id="qr-typed"
          value={typed}
          onChange={(event) => setTyped(event.target.value)}
          autoComplete="off"
          autoCapitalize="characters"
          spellCheck={false}
          disabled={busy}
        />
        <button
          type="submit"
          className="btn btn-block btn-outline"
          disabled={busy || !canSubmitCode(typed)}
        >
          {busy ? 'Registrando…' : 'Registrar código'}
        </button>
      </form>
    </section>
  );
}
