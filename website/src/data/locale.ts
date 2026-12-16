import { sitePath } from './site';

export const isRussian = (url: URL) => url.pathname.startsWith(sitePath('ru/'));
