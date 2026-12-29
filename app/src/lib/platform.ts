/**
 * True only in the build packed into the Android app (`vite build --mode native`,
 * ADR-0005). The value is fixed at build time, so the web build drops the code
 * behind it.
 */
export const isNativeApp = import.meta.env.MODE === 'native';
