-- Testes da migração 20261130000091: o mesmo título repetido no lote (vindo
-- da leitura dos recentes e da volta completa) não trava mais a gravação.
\set ON_ERROR_STOP 1

create function pg_temp.esperar(condicao boolean, mensagem text) returns void language plpgsql as $$
begin
  if not coalesce(condicao, false) then raise exception 'FALHOU: %', mensagem; end if;
  raise notice 'ok: %', mensagem;
end $$;

select set_config('teste.robo', (select integracao_id::text from integracao_robo limit 1), false);
select set_config('teste.chave', (select chave from integracao_robo limit 1), false);

-- Título 88001 aparece duas vezes (recentes e volta completa), com a
-- assinatura nova na segunda; a nota 88501 também vem repetida.
set role anon;
select robo_tiny_aplicar(current_setting('teste.robo')::uuid, current_setting('teste.chave'), $${
  "listados": [{"tipo": "pagar", "id": 88001, "assinatura": "a"},
               {"tipo": "receber", "id": 88002, "assinatura": "r"},
               {"tipo": "pagar", "id": 88001, "assinatura": "b"}],
  "notas": [{"id": 88501, "tipo": "S", "numero": "501", "serie": "1", "chave": null, "situacao": 6, "emissao": "2026-11-20",
             "contato_nome": "CLIENTE", "contato_documento": null, "valor": 100},
            {"id": 88501, "tipo": "S", "numero": "501", "serie": "1", "chave": null, "situacao": 6, "emissao": "2026-11-20",
             "contato_nome": "CLIENTE", "contato_documento": null, "valor": 120}],
  "estado": {"pagar_recentes": {"offset": 100}}
}$$::jsonb);
reset role;

select pg_temp.esperar(
  (select ultimo_erro is null from integracao_robo where integracao_id = current_setting('teste.robo')::uuid),
  'lote com título repetido grava sem erro');
select pg_temp.esperar(
  (select count(*) = 1 and min(assinatura) = 'b' and bool_and(pendente) from integracao_fila where tipo = 'pagar' and id_externo = 88001),
  'título repetido entra uma vez na fila, com a última leitura');
select pg_temp.esperar(
  (select count(*) = 1 from integracao_fila where tipo = 'receber' and id_externo = 88002),
  'os demais listados entram normalmente');
select pg_temp.esperar(
  (select valor = 120 from notas_tiny where tiny_id = 88501),
  'nota repetida grava uma vez, com a última leitura');
select pg_temp.esperar(
  (select (estado -> 'pagar_recentes' ->> 'offset') = '100' from integracao_robo where integracao_id = current_setting('teste.robo')::uuid),
  'a posição da leitura avança (não fica presa no mesmo ponto)');

-- Lote sem listados nem notas continua igual.
select pg_temp.esperar(tiny_lote_sem_repetidos('{"pagar": []}'::jsonb) = '{"pagar": []}'::jsonb, 'lote sem listagens não muda');
