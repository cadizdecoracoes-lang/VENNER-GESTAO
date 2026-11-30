-- Testes da migração 20261130000090: logins parados há mais de 2 horas são
-- encerrados no servidor; quem renovou há pouco continua entrando.
\set ON_ERROR_STOP 1

create function pg_temp.esperar(condicao boolean, mensagem text) returns void language plpgsql as $$
begin
  if not coalesce(condicao, false) then raise exception 'FALHOU: %', mensagem; end if;
  raise notice 'ok: %', mensagem;
end $$;

-- Sem o esquema de login do Supabase, a função não faz nada.
select pg_temp.esperar(public.encerrar_sessoes_paradas() = 0, 'sem auth.sessions não apaga nada');

-- Simula a tabela de sessões do Supabase (mesmas colunas de data).
create table auth.sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid,
  created_at timestamptz,
  updated_at timestamptz,
  refreshed_at timestamp
);
insert into auth.sessions (user_id, created_at, updated_at, refreshed_at) values
  (gen_random_uuid(), now() - interval '26 days', now() - interval '25 days', (now() - interval '25 days')::timestamp),  -- parada desde o começo do mês
  (gen_random_uuid(), now() - interval '10 days', now() - interval '20 minutes', (now() - interval '20 minutes')::timestamp), -- em uso
  (gen_random_uuid(), now() - interval '5 hours', now() - interval '5 hours', null),  -- entrou e nunca renovou
  (gen_random_uuid(), now() - interval '30 minutes', now() - interval '30 minutes', null); -- acabou de entrar

select pg_temp.esperar(public.encerrar_sessoes_paradas() = 2, 'apaga as duas sessões paradas');
select pg_temp.esperar((select count(*) from auth.sessions) = 2, 'sobram as duas em uso');
select pg_temp.esperar(public.encerrar_sessoes_paradas() = 0, 'rodar de novo não apaga mais nada');

-- O site não pode chamar a função.
select pg_temp.esperar(not has_function_privilege('authenticated', 'public.encerrar_sessoes_paradas(interval)', 'execute'), 'site não chama');
select pg_temp.esperar(not has_function_privilege('anon', 'public.encerrar_sessoes_paradas(interval)', 'execute'), 'visitante não chama');

drop table auth.sessions;
