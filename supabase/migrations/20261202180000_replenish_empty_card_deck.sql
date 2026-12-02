DO $fix$
DECLARE
  v_def text;
  v_old text := $old$if jsonb_array_length(v_deck)=0 then raise exception 'deck_empty'; end if;$old$;
  v_new text := $new$
if coalesce(jsonb_array_length(v_deck),0)=0 then
  -- Reshuffle a fresh 36-card deck when the current shoe is exhausted.
  select jsonb_agg(x.card order by random()) into v_deck
  from (
    select jsonb_build_object(
      'rank',r.rank,
      'suit',s.suit,
      'value',case r.rank when 'A' then 11 when 'K' then 4 when 'Q' then 3 when 'J' then 2 else r.rank::integer end
    ) as card
    from (values ('6'),('7'),('8'),('9'),('10'),('J'),('Q'),('K'),('A')) r(rank)
    cross join (values ('♠'),('♥'),('♦'),('♣')) s(suit)
  ) x;
end if;
$new$;
BEGIN
  SELECT pg_get_functiondef('public.game_action(integer,text)'::regprocedure) INTO v_def;
  IF position(v_old in v_def)=0 THEN
    IF position('Reshuffle a fresh 36-card deck when the current shoe is exhausted.' in v_def)=0 THEN
      RAISE EXCEPTION 'Could not find deck_empty guard in game_action';
    END IF;
  ELSE
    v_def:=replace(v_def,v_old,v_new);
  END IF;
  EXECUTE v_def;
END
$fix$;
