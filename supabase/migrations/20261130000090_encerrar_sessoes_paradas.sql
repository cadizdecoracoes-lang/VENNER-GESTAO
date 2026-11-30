-- Encerra no servidor os logins parados.
--
-- O site já desconecta depois de 15 minutos sem uso (SaidaPorInatividade), mas
-- só quando a tela é aberta de novo. Se o navegador nunca volta, o login fica
-- valendo no Supabase para sempre (ex.: sessão aberta desde 04/11).
--
-- Quem está usando o sistema renova o login sozinho pelo menos uma vez por hora
-- (o acesso do Supabase dura 1 hora). Então um login que não é renovado há mais
-- de 2 horas não tem nenhuma tela aberta: ele é apagado de auth.sessions, o que
-- derruba também o refresh token, e a pessoa precisa entrar de novo.
-- Roda a cada 10 minutos pelo pg_cron e uma vez agora, para limpar os antigos.

create or replace function public.encerrar_sessoes_paradas(limite interval default interval '2 hours')
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  apagadas integer := 0;
begin
  -- No Postgres dos testes não existe o esquema de login do Supabase.
  if to_regclass('auth.sessions') is null then
    return 0;
  end if;
  execute $sql$
    delete from auth.sessions
     where coalesce(refreshed_at::timestamptz, updated_at, created_at) < now() - $1
  $sql$ using limite;
  get diagnostics apagadas = row_count;
  return apagadas;
end;
$$;

-- Só o próprio banco (pg_cron) chama: ninguém do site.
revoke all on function public.encerrar_sessoes_paradas(interval) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on function public.encerrar_sessoes_paradas(interval) from anon, authenticated;
  end if;
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('encerrar-sessoes-paradas', '*/10 * * * *', 'select public.encerrar_sessoes_paradas()');
  end if;
end;
$$;

select public.encerrar_sessoes_paradas();
