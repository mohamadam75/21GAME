DO $patch$
DECLARE
  v_def text;
  v_old_block text := $old$
    if coalesce(gs->>'phase','')='settled' and coalesce((gs->>'banker_counted_round')::integer,-1)<>coalesce(ps.round_no,0) then
      gs:=jsonb_set(gs,'{banker_hands_played}',to_jsonb(coalesce((gs->>'banker_hands_played')::integer,0)+1),true);
      gs:=jsonb_set(gs,'{banker_counted_round}',to_jsonb(coalesce(ps.round_no,0)),true);
    end if;
$old$;
  v_new_block text := $new$
    if coalesce(gs->>'phase','')='settled' and coalesce((gs->>'banker_counted_round')::integer,-1)<>coalesce(ps.round_no,0) then
      -- Count a banking round only after the banker has played every opponent once.
      -- Opponent order descends by seat_no, wraps once, then returns to the first opponent.
      select s.user_id into next_uid
      from public.table_seats s
      where s.table_id=p_table_id and s.user_id<>banker
        and s.seat_no < coalesce((select seat_no from public.table_seats
          where table_id=p_table_id and user_id=nullif(gs->>'current_opponent','')::uuid),2147483647)
      order by s.seat_no desc limit 1;
      if next_uid is null then
        select user_id into next_uid from public.table_seats
        where table_id=p_table_id and user_id<>banker order by seat_no desc limit 1;
      end if;

      select s.user_id into first_opponent
      from public.table_seats s
      where s.table_id=p_table_id and s.user_id<>banker
        and s.seat_no < (select seat_no from public.table_seats
          where table_id=p_table_id and user_id=banker)
      order by s.seat_no desc limit 1;
      if first_opponent is null then
        select user_id into first_opponent from public.table_seats
        where table_id=p_table_id and user_id<>banker order by seat_no desc limit 1;
      end if;

      if next_uid=first_opponent then
        gs:=jsonb_set(gs,'{banker_hands_played}',
          to_jsonb(coalesce((gs->>'banker_hands_played')::integer,0)+1),true);
      end if;
      gs:=jsonb_set(gs,'{banker_counted_round}',to_jsonb(coalesce(ps.round_no,0)),true);
    end if;
$new$;
BEGIN
  SELECT pg_get_functiondef('public.game_action(integer,text)'::regprocedure) INTO v_def;

  IF position('first_opponent uuid;' in v_def)=0 THEN
    v_def:=replace(v_def,'  same_banker boolean;','  same_banker boolean;'||E'\n  first_opponent uuid;');
  END IF;

  IF position(v_old_block in v_def)>0 THEN
    v_def:=replace(v_def,v_old_block,v_new_block);
  ELSIF position('Count a banking round only after the banker has played every opponent once.' in v_def)=0 THEN
    RAISE EXCEPTION 'Could not find banker round counter block';
  END IF;
  EXECUTE v_def;
END
$patch$;
