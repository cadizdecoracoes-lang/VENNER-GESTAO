-- Robô do Tiny parado desde 19/11: desde que passou a ler duas vezes os
-- títulos com vencimento perto de hoje (para as baixas chegarem rápido), o
-- mesmo título às vezes vem repetido no lote. O banco recusava gravar o lote
-- inteiro ("ON CONFLICT DO UPDATE command cannot affect row a second time"),
-- e nada do Tiny (títulos novos, baixas, alterações) chegava ao sistema.
--
-- Agora o lote é limpo antes de gravar: cada registro listado (tipo + id) e
-- cada nota fiscal (id) entra uma vez só, ficando a última leitura. O resto
-- da gravação é o mesmo de antes.

create or replace function public.tiny_lote_sem_repetidos(lote jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select lote
    || case when jsonb_typeof(lote -> 'listados') = 'array' then jsonb_build_object('listados', coalesce((
         select jsonb_agg(u.l order by u.n)
         from (select distinct on (l ->> 'tipo', l ->> 'id') l, n
               from jsonb_array_elements(lote -> 'listados') with ordinality as x(l, n)
               order by l ->> 'tipo', l ->> 'id', n desc) u), '[]'::jsonb)) else '{}'::jsonb end
    || case when jsonb_typeof(lote -> 'notas') = 'array' then jsonb_build_object('notas', coalesce((
         select jsonb_agg(u.t order by u.n)
         from (select distinct on (t ->> 'id') t, n
               from jsonb_array_elements(lote -> 'notas') with ordinality as x(t, n)
               order by t ->> 'id', n desc) u), '[]'::jsonb)) else '{}'::jsonb end;
$$;

revoke all on function public.tiny_lote_sem_repetidos(jsonb) from public;

create or replace function public.robo_tiny_aplicar(integracao uuid, chave_robo text, lote jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  saida jsonb;
  erro text := nullif(lote ->> 'erro', '');
begin
  perform public.robo_tiny_conferir(integracao, chave_robo);
  -- O mesmo título pode vir em duas listagens da mesma leitura.
  lote := public.tiny_lote_sem_repetidos(lote);
  begin
    saida := public.tiny_aplicar(integracao, lote);
    perform set_config('venner.leitura_tiny', 'sim', true);
    perform public.tiny_etapa_igual(lote);
    perform set_config('venner.leitura_tiny', '', true);
    saida := saida || jsonb_build_object('compras', public.tiny_aplicar_compras(integracao, lote),
                                         'notas', public.tiny_aplicar_notas(integracao, lote));
    if lote ? 'receber_ciclo_inicio' then
      update public.integracao_fila f set pendente = true, atualizado_em = now()
      where f.integracao_id = integracao and f.tipo = 'receber' and f.erro is null and not f.pendente
        and ((f.visto_em < (lote ->> 'receber_ciclo_inicio')::timestamptz
              and exists (select 1 from public.contas_receber r
                          where r.tiny_id = f.id_externo
                            and (r.situacao = 'aberto' or r.vencimento >= coalesce((lote ->> 'historico_desde')::date, date '2026-01-01'))))
             or f.id_externo in (select public.receber_difere_do_tiny(integracao)));
    end if;
  exception when others then
    erro := 'Erro ao gravar a leitura: ' || sqlerrm;
    saida := null;
  end;
  update public.integracao_robo set
    estado = case when saida is not null then coalesce(lote -> 'estado', estado) else estado end,
    executando_ate = null,
    ok_em = case when erro is null then now() else ok_em end,
    ultimo_erro = erro,
    resumo = coalesce(saida, public.integracao_robo.resumo)
  where integracao_id = integracao;
  update public.integracoes_plataforma set ultima_sincronizacao = now()
  where id = integracao and saida is not null and ultima_sincronizacao is distinct from now();
  return coalesce(saida, jsonb_build_object('erro', erro));
end;
$$;
