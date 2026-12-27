-- AP-4.1 – subtitles fetched once from OpenSubtitles (only the edge function reads and writes them)
create table if not exists public.couchpotato_subtitles (
  key text primary key,
  vtt text,
  name text,
  created_at timestamptz not null default now()
);
alter table public.couchpotato_subtitles enable row level security;
