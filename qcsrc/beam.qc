/*
 * The predicted lightning beam.
 *
 * The engine keys a beam to its owner, and replaces one only with another of
 * the same owner. A beam created here cannot claim the player as its owner,
 * so the server's bolt does not replace ours: both are drawn, and ours stays
 * where it was last put. So we re-issue the bolt every frame to keep it on
 * the player, stand down once the server sends its own, and retract ours when
 * we do.
 */

static float	beam_until;		// keep re-issuing our beam until this client time
static float	beam_server_until;	// the server is feeding us beams until this client time
static float	beam_issued;		// we have a bolt live that needs retracting
static float	beam_seen_until;	// the server has shown us firing, whatever we stand in
static float	beam_shot;		// when a shot of ours last drew one
static float	beam_aimed;		// beam_end is where the last shot was aimed
static vector	beam_end;

/*
 * Stop predicting a beam. beam_issued is left alone: a bolt already drawn
 * still has to be retracted, which the next Beam_Draw does.
 */
void Beam_Clear(void)
{
	beam_until = 0;
	beam_server_until = 0;
	beam_seen_until = 0;
}

/*
 * True while the server's own beam is arriving, when drawing ours as well
 * would double the bolt. The server only sends one while the player is
 * firing, so this has to lapse or the next burst would not be predicted.
 */
static float Beam_ServerLive(void)
{
	return cltime < beam_server_until;
}

// Called when a lightning state fires. Only arms the beam; it is drawn every
// rendered frame so it tracks the view rather than lurching once per shot.
void Beam_Predict(void)
{
	if (!autocvar_cl_predict_beam)
		return;

	if (Beam_ServerLive())
		return;

	beam_until = cltime + BEAM_HOLD;
	beam_shot = cltime;
	beam_aimed = FALSE;
}

/*
 * Retract our bolt.
 *
 * A beam cannot be deleted from here, and the server's bolt never replaces
 * ours, so left alone it hangs for a fifth of a second where the player was
 * standing. Re-issuing it with no length leaves the engine no segments to
 * draw.
 */
static void Beam_Retract(void)
{
	if (!beam_issued)
		return;

	te_lightning2(viewweapon, pmove_org, pmove_org);
	beam_issued = FALSE;
	beam_aimed = FALSE;
}

void Beam_Draw(void)
{
	vector start, end, org;
	float contents;
	float until = beam_until;

	// While the trigger is held the next shot is due, and it may be a little late.
	if (input_buttons & BUTTON_ATTACK)
		until += BEAM_LATE;

	if (cltime >= until || Beam_ServerLive()
		|| !Pred_WeaponEnabled() || !player_playable)
	{
		Beam_Retract();
		return;
	}

	/*
	 * Start where the engine anchors a beam that the player owns, whatever
	 * start the server sent for it: under the eye, which on stairs is let up
	 * more slowly than the player. Ours is drawn from exactly the point it is
	 * given, and one nearer the camera puts the first segment of the bolt on
	 * the lens, which fills the screen with white.
	 */
	start = getproperty(VF_ORIGIN) - '0 0 22';

	/*
	 * A discharge underwater is not a beam; the server handles that case and we
	 * would only draw a bolt that never existed. It goes by the middle of the
	 * player's box. Before a match there is a beam there too, which only the
	 * server's own tells.
	 */
	contents = pointcontents(pmove_org + move_view_shift + '0 0 4');
	if (cltime >= beam_seen_until
		&& (contents == CONTENT_WATER || contents == CONTENT_SLIME || contents == CONTENT_LAVA))
	{
		Beam_Retract();
		return;
	}

	/*
	 * Aim as the server fires and as the engine aims the player's own beam:
	 * along the view from 16 units above the origin, whatever height the bolt
	 * is drawn from. Traced from the start above, the bolt would hit 16 units
	 * under the crosshair. With cl_fakeshaft_extra_updates 0 ezQuake aims it
	 * only as a shot arrives, and in between leaves its end where it was.
	 */
	makevectors(view_angles);
	org = pmove_org + move_view_shift;
	org_z += 16;
	end = org + v_forward * BEAM_RANGE;

	/*
	 * Trace without the entities the server sends, as the projectiles do;
	 * viewweapon carries that restriction. The server's own trace ignores the
	 * firing player, whom we cannot name as the entity to skip, and ours would
	 * stop on them at the muzzle.
	 */
	if (!beam_aimed || !engine_is_ezquake || cvar("cl_fakeshaft_extra_updates"))
	{
		traceline(org, end, MOVE_NOMONSTERS, viewweapon);
		beam_end = trace_endpos;
		beam_aimed = TRUE;
	}

	// The engine moves the start of the own beam of the player sideways by r_shiftbeam.
	start += v_right * cvar("r_shiftbeam");

	te_lightning2(viewweapon, start, beam_end);
	beam_issued = TRUE;
}

/*
 * The server's beam for us has arrived. The engine would draw it from where
 * its own prediction has the player, not from the view, which is drawn where
 * the replay has them; on a plat or the big floor of dm2 the two are tens of
 * units apart, and the bolt swings across the screen as the player strafes.
 * So while ours is drawn, the server's is taken from the engine. It is only of
 * use where none of our shots was: after one it is that shot's, and would keep
 * the bolt up for a round trip after the trigger was let go. Returns whether it
 * was taken, in which case the rest of it has been read.
 */
float Beam_ServerArrived(void)
{
	if (autocvar_cl_predict_beam && Pred_WeaponEnabled() && player_playable)
	{
		Read_Coords();
		Read_Coords();
		if (cltime - beam_shot > BEAM_ECHO)
		{
			beam_until = cltime + BEAM_SERVER_HOLD;
			beam_aimed = FALSE;
		}
		beam_seen_until = cltime + BEAM_SERVER_HOLD;
		return TRUE;
	}

	beam_server_until = cltime + BEAM_SERVER_HOLD;
	beam_until = 0;
	return FALSE;
}
