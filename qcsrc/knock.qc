/*
 * The kick of the player's own rockets and grenades, predicted.
 *
 * The server holds back from a player the splash of their own rocket, and of
 * their own grenade whose fuse runs out, and lands it between two of their own
 * commands once their weapon clock is far enough past the shot: by as long as
 * the rocket took to get where it went off, less a little, or by as long as
 * the grenade's fuse. It lands before the first command whose clock, as the
 * command before it left it, has got that far, and then that command moves
 * them. That is the same pair of commands whatever the player's ping, and the
 * replay can find it too, so the kick is felt as the rocket the player watched
 * goes off, or as the fuse runs out, rather than a round trip later. The
 * player's movement is replayed with the kick, and the view shifted by how far
 * that takes them from where the engine has them; see move.qc.
 *
 * No kick is kept from one view frame to the next. Like everything else in the
 * replay, the kicks are found afresh each time from what the server last sent
 * and the commands it has not seen yet, in three places that never hold the
 * same shot in what one packet says:
 *   - the splashes the server holds for the player's clock, which say exactly
 *     when and where;
 *   - the player's own rockets and grenades still out on the server, which
 *     say when they were fired, and a grenade when its fuse runs out;
 *   - the rockets fired in the commands being replayed. A grenade fired in
 *     one needs nothing from here: the server's own arrives long before its
 *     fuse runs out.
 * A splash that has landed is in the velocity the server sends and is held no
 * longer, and a rocket or grenade that goes off leaves the server's entities
 * in the frame its splash is held or lands.
 *
 * Only the world stops a predicted rocket or turns a grenade run on from where
 * the server last had it, and only the world shields the player from a splash.
 * One that goes off against a door, a platform or a player on the server, or a
 * grenade that one of those knocks off its way, is put right once the server's
 * own word on it arrives.
 *
 * The explosion goes with the kick. The server shows it as the rocket or the
 * grenade goes off there, and that reaches the player up to a round trip after
 * the kick they feel: a rocket fired at their feet goes off on the command
 * that fires it. So the explosion of a splash that kicks them is shown here as
 * it lands, and the server's own for it is not shown when it comes. Whichever
 * of the two comes first is the one the player sees; see Knock_Blast.
 */

// keep these in step with the server's weapons.c and combat.c
const float KNOCK_RADIUS		= 160;		// how far a splash reaches
const float KNOCK_DAMAGE		= 120;		// ... and its damage where it goes off
const float KNOCK_PUSH			= 8;		// how fast a point of damage pushes the player
const float KNOCK_ALLOWANCE		= 0.038;	// a splash lands this long before its rocket gets there
const float KNOCK_LEAD_MIN		= 0.013;	// ... and with the shot when that leaves no more than this
const float KNOCK_FUSE			= 2.5;		// a grenade's splash lands this long after the shot
const vector KNOCK_CENTRE		= '0 0 4';	// the middle of the player's box, from their origin

const float KNOCK_RANGE			= 2048;		// a rocket is followed no further than this
/*
 * The server learns that one of the player's rockets has hit, or that the fuse
 * of one of their grenades has run out, before its splash is due. So one still
 * among the server's entities with a due clock already behind the replay's
 * start is either a rocket that has flown on past where it was traced to, or
 * one that has gone off with its removal yet to reach us while its splash has
 * landed and is in the velocity the server sends; to kick the player from it
 * again would kick them twice. This much is allowed for one that goes off
 * within a server frame of its due clock.
 */
const float KNOCK_LATE			= 0.03;
/*
 * A replay covers about a round trip of commands, and in that the player does
 * not get this much nearer to a splash than its reach. One further off neither
 * starts the player moving nor has the replay run again.
 */
const float KNOCK_NEAR			= 512;
const float KNOCK_SLACK			= 0.05;		// a splash this long past the last replay's clock may fall in this one
const float KNOCK_SAME_SHOT		= 0.05;		// shots closer than this on the clock are the same shot
const float KNOCK_MAX			= 8;

// the explosion of a splash that kicks the player
const float BLAST_BACK			= 8;		// the server shows a rocket's this far back along its flight
const float BLAST_SAME			= 48;		// the server's explosion this near to ours is the same one
const float BLAST_TTL			= 1;		// ... if it comes within this long, in which ours is not shown again
const float BLAST_HEARD			= 0.2;		// one the server showed this long ago is not shown again by us
const float BLAST_MAX			= 4;

// where a kick was found
enum
{
	KNOCK_HELD,		// a splash the server holds for the player's clock
	KNOCK_FLYING,	// one of their rockets the server has in flight
	KNOCK_FIRED,	// a rocket fired on a command being replayed
	KNOCK_GRENADE	// one of their grenades the server has, which goes off on its fuse
};

/*
 * Worked out once for each of the player's own rockets in flight on the
 * server, which flies straight on from where it was fired.
 */
.float	knock_clock;	// the fire_clock the rest are for
.float	knock_hits;		// its splash could kick the player
.vector	knock_org;
.float	knock_due;

/*
 * For one of their grenades on the server, knock_org is worked out again from
 * each sample of where it is, as it bounces.
 */
.float	knock_sample;	// the s_time knock_org is for

/*
 * The kicks of this run of the replay. They are kept in arrays of their own,
 * not in an array of structs: version 6 bytecode stores only the first
 * component of a vector into one of those at an index known at run time.
 */
static float	kick_count;
static float	kick_fired[KNOCK_MAX];		// the shot, on the weapon clock
static float	kick_due[KNOCK_MAX];		// it lands once a command starts with the clock this far on
static vector	kick_org[KNOCK_MAX];		// where it goes off
static vector	kick_show[KNOCK_MAX];		// where its explosion is shown
static float	kick_source[KNOCK_MAX];		// KNOCK_HELD and so on
static float	kick_applied[KNOCK_MAX];	// it has come due in this run

/*
 * The explosions of the player's own shots that have been shown. Unlike the
 * kicks these are remembered from one view frame to the next: an explosion is
 * shown once, and the server's own for it comes later.
 */
static float	blast_fired[BLAST_MAX];		// the shot, on the weapon clock
static vector	blast_org[BLAST_MAX];		// where it was shown
static float	blast_until[BLAST_MAX];		// it is remembered while this is ahead of cltime
static float	blast_open[BLAST_MAX];		// the server's own for it has yet to come

// ... and the explosions the server has shown that were none of those
static vector	heard_org[BLAST_MAX];
static float	heard_until[BLAST_MAX];

static float	knock_on;			// kicks are predicted in this run of the replay
static float	knock_base_clock;	// the weapon clock the run starts from

/*
 * How far the last replay's clock got past the server's, which is about how
 * far this one's will. A splash due later than that need not have the player
 * moved from the start; if it does come due, the replay runs again.
 */
static float	knock_window;

// cl_predict_debug tells of each shot and kick once
static float	knock_shot_shown;	// the newest shot told of, by command
static float	knock_kick_shown;	// ... and kick, by the clock it was fired at

// where Knock_Flight found a rocket goes off, and when its splash is due
static vector	flight_org;
static float	flight_lead;
static float	flight_due;

/*
 * Whether kicks are predicted at all. The server says what it scales them by,
 * which is 0 where they are not to be predicted: where the splash would not
 * push the player, or would push them by more than its damage says.
 */
static float Knock_Enabled(void)
{
	if (!autocvar_cl_predict_knockback || !player_playable)
		return FALSE;

	return Move_KickScale() != 0;
}

// Whether the kick of a shot fired at this time has been found already.
static float Knock_Known(float fire, float within)
{
	for (float i = 0; i < kick_count; i++)
	{
		if (fabs(kick_fired[i] - fire) <= within)
			return TRUE;
	}

	return FALSE;
}

static void Knock_Add(float fire, float due, vector org, vector show, float source)
{
	if (kick_count >= KNOCK_MAX)
		return;

	kick_fired[kick_count] = fire;
	kick_due[kick_count] = due;
	kick_org[kick_count] = org;
	kick_show[kick_count] = show;
	kick_source[kick_count] = source;
	kick_applied[kick_count] = FALSE;
	kick_count++;
}

// Whether a splash may yet reach the player in this replay; see KNOCK_NEAR.
static float Knock_Near(vector org)
{
	return vlen(org - pmove_org) <= KNOCK_NEAR;
}

/*
 * Where the server shows the explosion of a rocket that goes off at org: back
 * the way it came, clear of what it hit. A grenade's is shown where it is.
 */
static vector Knock_BlastPoint(vector org, vector vel)
{
	return org - normalize(vel) * BLAST_BACK;
}

// Whether the player has seen the explosion of the shot fired at this time.
static float Knock_Blasted(float fire)
{
	for (float i = 0; i < BLAST_MAX; i++)
	{
		if (blast_until[i] <= cltime)
			continue;
		if (fabs(blast_fired[i] - fire) <= KNOCK_SAME_SHOT)
			return TRUE;
	}

	return FALSE;
}

// The explosion of that shot has been seen, and the server's own for it has
// yet to come if open is set.
static void Knock_BlastNote(float fire, vector org, float open)
{
	float slot = 0;

	// in place of the one forgotten first, or soonest
	for (float i = 1; i < BLAST_MAX; i++)
	{
		if (blast_until[i] < blast_until[slot])
			slot = i;
	}

	blast_fired[slot] = fire;
	blast_org[slot] = org;
	blast_until[slot] = cltime + BLAST_TTL;
	blast_open[slot] = open;
}

// The player's own rocket or grenade of that shot has gone off, as far as
// they have seen, and is drawn no more.
static void Knock_Hide(float fire)
{
	for (entity e = world; (e = findfloat(e, owner_num, player_localentnum)); )
	{
		if (e.is_local || !e.fire_clock)
			continue;

		if (fabs(e.fire_clock - fire) <= KNOCK_SAME_SHOT)
			e.gone_off = TRUE;
	}
}

/*
 * The server says something has exploded at org. Returns true for an explosion
 * the player has been shown already, which the engine is then not to show.
 */
float Knock_ServerExplosion(vector org)
{
	float slot = -1;

	for (float i = 0; i < BLAST_MAX; i++)
	{
		if (blast_until[i] <= cltime)
			continue;
		if (!blast_open[i])
			continue;
		if (vlen(blast_org[i] - org) > BLAST_SAME)
			continue;

		// of two in one place, the one shown first
		if (slot >= 0)
		{
			if (blast_until[i] >= blast_until[slot])
				continue;
		}

		slot = i;
	}

	if (slot >= 0)
	{
		blast_open[slot] = FALSE;

		if (autocvar_cl_predict_debug)
			print(sprintf("knock: the server's explosion at %s is not shown again\n", vtos(org)));

		return TRUE;
	}

	/*
	 * None that has been shown here. It may be one that is about to be: the
	 * server shows the explosion of a rocket that flew for a while a moment
	 * before its splash is due. So it is kept in mind for that long.
	 */
	slot = 0;

	for (float i = 1; i < BLAST_MAX; i++)
	{
		if (heard_until[i] < heard_until[slot])
			slot = i;
	}

	heard_org[slot] = org;
	heard_until[slot] = cltime + BLAST_HEARD;

	return FALSE;
}

/*
 * The splash of kick i has pushed the player on a command whose effects are
 * shown now. Its explosion is shown with it, once, and from then on the rocket
 * or grenade is not drawn.
 */
static void Knock_Blast(float i)
{
	float fire = kick_fired[i];
	vector at = kick_show[i];

	/*
	 * The server takes hold of a splash as the rocket or grenade goes off
	 * there, and shows the explosion then. So the word of a held splash never
	 * comes ahead of that of its explosion.
	 */
	if (kick_source[i] == KNOCK_HELD)
		return;

	if (Knock_Blasted(fire))
		return;

	// the server's has just been shown
	for (float j = 0; j < BLAST_MAX; j++)
	{
		if (heard_until[j] <= cltime)
			continue;
		if (vlen(heard_org[j] - at) > BLAST_SAME)
			continue;

		heard_until[j] = 0;
		Knock_BlastNote(fire, at, FALSE);
		Knock_Hide(fire);

		if (autocvar_cl_predict_debug)
			print(sprintf("knock: explosion at %s was the server's to show\n", vtos(at)));

		return;
	}

	// the engine's own explosion, as it would show the server's
	te_explosion(at);
	Knock_BlastNote(fire, at, TRUE);
	Knock_Hide(fire);

	if (autocvar_cl_predict_debug)
		print(sprintf("knock: explosion shown at %s\n", vtos(at)));
}

/*
 * Where a rocket fired from muzzle at vel goes off, and when its splash is due
 * for one fired at this time on the weapon clock, as the server reckons them in
 * T_MissileTouch. Returns false for a rocket whose splash is not predicted: one
 * the server takes away in the sky, or one that flies further than is
 * followed.
 */
static float Knock_Flight(vector muzzle, vector vel, float fire)
{
	float speed = vlen(vel);

	if (!speed)
		return FALSE;

	// viewweapon restricts the trace to the world; see Beam_Draw
	traceline(muzzle, muzzle + normalize(vel) * KNOCK_RANGE, MOVE_NOMONSTERS, viewweapon);

	// one fired from inside a wall goes off where it starts
	if (trace_startsolid)
		flight_org = muzzle;
	else if (trace_fraction == 1)
		return FALSE;
	else
		flight_org = trace_endpos;

	if (pointcontents(flight_org) == CONTENT_SKY)
		return FALSE;

	flight_lead = vlen(flight_org - muzzle) / speed - KNOCK_ALLOWANCE;
	flight_due = fire + ((flight_lead > KNOCK_LEAD_MIN) ? flight_lead : 0);

	return TRUE;
}

// Where one of the player's rockets in flight on the server goes off; see knock_clock.
static void Knock_Follow(entity e)
{
	if (e.knock_clock == e.fire_clock)
		return;

	e.knock_clock = e.fire_clock;
	e.knock_hits = FALSE;

	// the server sends where it was fired from along with its clock
	if (e.s_spawn_origin == '0 0 0')
		return;

	e.knock_hits = Knock_Flight(e.s_spawn_origin, e.s_velocity, e.fire_clock);
	e.knock_org = flight_org;
	e.knock_due = flight_due;
}

/*
 * One of the player's own grenades on the server, whose fuse runs out at
 * explode_time on the server's clock. Its splash is due once the weapon clock
 * has got as far past the shot as the fuse is long, and it goes off wherever
 * the grenade has got to by then. The run of the replay starts with the clock
 * at clock. Returns whether the player is to be moved from the start of the
 * run for it.
 */
static float Knock_Fuse(entity e, float clock)
{
	// the same sum, in the same precision, as the server's
	float due = e.fire_clock + KNOCK_FUSE;

	if (!e.explode_time)
		return FALSE;

	// gone off; see KNOCK_LATE
	if (due < clock - KNOCK_LATE)
		return FALSE;

	/*
	 * Due further on than this run of the replay should get, by how far the
	 * last one got, as a grenade is for most of its time: where it goes off is
	 * not worked out until then.
	 */
	if (due > clock + knock_window + KNOCK_SLACK)
		return FALSE;

	// gone off, with its splash held in a packet that its removal lags, as a rocket's can
	if (Knock_Known(e.fire_clock, 0))
		return FALSE;

	// A sample of it comes every server frame, so this is worked out with each.
	if (e.knock_sample != e.s_time)
	{
		e.knock_sample = e.s_time;
		e.knock_org = Projectile_FuseOrigin(e);
	}

	Knock_Add(e.fire_clock, due, e.knock_org, e.knock_org, KNOCK_GRENADE);

	// it may come due in this run, as a rocket in flight may
	return Knock_Near(e.knock_org);
}

/*
 * A run of the replay is about to start, from the server's state, in which the
 * weapon clock is at clock. Finds the kicks the server knows of, and has the
 * player moved from the start of the run when one of them may come due in it.
 */
void Knock_ReplayBegin(float clock)
{
	float wake = FALSE;

	kick_count = 0;
	knock_base_clock = clock;
	knock_on = Knock_Enabled();

	if (!knock_on)
		return;

	// A held splash lands within the next round trip of commands, if not on the next.
	for (float i = 0; i < Move_SplashCount(); i++)
	{
		// its explosion is the server's to show; see Knock_Blast
		Knock_Add(Move_SplashFired(i), Move_SplashDue(i), Move_SplashOrigin(i),
		          Move_SplashOrigin(i), KNOCK_HELD);
		wake = TRUE;
	}

	for (entity e = world; (e = findfloat(e, owner_num, player_localentnum)); )
	{
		// The server sends the clocks with the player's own rockets and grenades alone.
		if (e.is_local || !e.fire_clock)
			continue;

		/*
		 * One whose explosion the player has seen is not drawn, whether it
		 * was here then or has only now come. Its kick is found as before.
		 */
		e.gone_off = Knock_Blasted(e.fire_clock);

		if (e.proj_kind == PROJ_GRENADE)
		{
			if (Knock_Fuse(e, clock))
				wake = TRUE;

			continue;
		}

		/*
		 * A rocket that has gone off is gone, but the packet that says so
		 * can lag one that holds its splash. The server keeps the one fire
		 * clock for both.
		 */
		if (Knock_Known(e.fire_clock, 0))
			continue;

		Knock_Follow(e);

		if (!e.knock_hits)
			continue;

		// One that should have gone off by now; see KNOCK_LATE.
		if (e.knock_due < clock - KNOCK_LATE)
			continue;

		Knock_Add(e.fire_clock, e.knock_due, e.knock_org,
		          Knock_BlastPoint(e.knock_org, e.s_velocity), KNOCK_FLYING);

		if (e.knock_due <= clock + knock_window + KNOCK_SLACK && Knock_Near(e.knock_org))
			wake = TRUE;
	}

	if (wake)
		Move_Start();
}

/*
 * A shot is fired on the command being replayed, at this time on the weapon
 * clock, once the command has moved the player. This comes for every shot on
 * every run of the replay, as its splash is found afresh each time.
 */
void Knock_Shot(float widx, float a, float frame, float fire, float predflags)
{
	vector org, muzzle, vel;
	float hits;

	// A grenade's is found from the server's own, which comes long before its fuse runs out.
	if (!knock_on || Weapon_ItemFlag(widx) != IT_ROCKET_LAUNCHER)
		return;

	/*
	 * The server's own rocket for this shot can come in ahead of the snapshot
	 * that has run the command it was fired on. The two clocks it was fired at
	 * are added up apart, so they are not quite the same.
	 */
	if (Knock_Known(fire, KNOCK_SAME_SHOT))
		return;

	org = Move_Running() ? Move_Origin() : Pred_OriginForFrame(frame);
	muzzle = Projectile_Muzzle(widx, a, predflags, org);
	vel = Projectile_LaunchVelocity(widx, a, predflags);
	hits = Knock_Flight(muzzle, vel, fire);

	if (hits)
	{
		Knock_Add(fire, flight_due, flight_org, Knock_BlastPoint(flight_org, vel),
		          KNOCK_FIRED);
	}

	if (autocvar_cl_predict_debug && frame > knock_shot_shown)
	{
		knock_shot_shown = frame;

		if (hits)
		{
			print(sprintf("knock: rocket on frame %g goes off at %s, lead %g, due %g\n",
			              frame, vtos(flight_org), flight_lead, flight_due));
		}
		else
		{
			print(sprintf("knock: rocket on frame %g leaves no splash to predict\n", frame));
		}
	}
}

// Whether nothing in the world stands between two points.
static float Knock_Clear(vector from, vector to)
{
	traceline(from, to, MOVE_NOMONSTERS, viewweapon);
	return trace_fraction == 1;
}

// The four corners of half the player's box, at this height above their origin.
static float Knock_ClearAt(vector x, vector org, float z)
{
	if (Knock_Clear(x, org + [8, 8, z]))
		return TRUE;
	if (Knock_Clear(x, org + [-8, 8, z]))
		return TRUE;
	if (Knock_Clear(x, org + [-8, -8, z]))
		return TRUE;

	return Knock_Clear(x, org + [8, -8, z]);
}

/*
 * Whether a splash at x reaches the player at org, as CanDamage on the server
 * decides: their origin, and then the corners of half their box level with it,
 * at its top and at its bottom. Here only the world can stand in the way.
 */
static float Knock_Reaches(vector x, vector org)
{
	if (Knock_Clear(x, org))
		return TRUE;
	if (Knock_ClearAt(x, org, 0))
		return TRUE;
	if (Knock_ClearAt(x, org, 16))
		return TRUE;

	return Knock_ClearAt(x, org, -12);
}

static string Knock_Source(float source)
{
	if (source == KNOCK_HELD)
		return "held splash";
	if (source == KNOCK_FLYING)
		return "rocket in flight";
	if (source == KNOCK_GRENADE)
		return "grenade";

	return "rocket just fired";
}

// Whether to tell of the kick of a shot fired at this time; see knock_kick_shown.
static float Knock_Tell(float fire)
{
	if (!autocvar_cl_predict_debug || fire <= knock_kick_shown)
		return FALSE;

	knock_kick_shown = fire;
	return TRUE;
}

/*
 * A splash lands on the player before the command about to be replayed, as the
 * server lands it: they are pushed away from where it went off, by as much as
 * the damage it does them, if it reaches them at all. Its explosion is shown
 * if show is set, which says that what the command before has to show is
 * shown by now.
 *
 * Returns true when the player is not being moved and it may reach them.
 */
static float Knock_Land(float i, float frame, float show)
{
	vector x = kick_org[i];
	vector org, push;
	float d, points;

	if (!Move_Running())
		return Knock_Near(x);

	org = Move_Origin();
	d = vlen(x - (org + KNOCK_CENTRE));

	if (d > KNOCK_RADIUS)
	{
		if (Knock_Tell(kick_fired[i]))
		{
			print(sprintf("knock: %s lands before frame %g, %g units off\n",
			              Knock_Source(kick_source[i]), frame, d));
		}
		return FALSE;
	}

	if (!Knock_Reaches(x, org))
	{
		if (Knock_Tell(kick_fired[i]))
		{
			print(sprintf("knock: %s lands before frame %g behind a wall\n",
			              Knock_Source(kick_source[i]), frame));
		}
		return FALSE;
	}

	// half the damage to the one who fired it
	points = (KNOCK_DAMAGE - 0.5 * d) * 0.5 * Move_KickScale();
	push = normalize(org - x) * points * KNOCK_PUSH;

	Move_SetVelocity(Move_Velocity() + push);

	if (Knock_Tell(kick_fired[i]))
	{
		print(sprintf("knock: %s kicks before frame %g by %s\n",
		              Knock_Source(kick_source[i]), frame, vtos(push)));
	}

	if (show)
		Knock_Blast(i);

	return FALSE;
}

/*
 * The command about to be replayed starts with the weapon clock at clock, and
 * every splash due by then lands before it: before the hook's pull, the
 * player's movement and anything else the command does, as on the server.
 * show says whether the explosion of one that kicks the player is to be shown
 * yet; see Knock_Land.
 *
 * Returns true when this run of the replay has to stop here and start again
 * with the player moved from the start, as a splash came due near them while
 * they were not being moved. From here on it would only be wrong. A base that
 * is not the one for this replay cannot move them; then the run goes on, and
 * the view holds on to the shift it had, as it does for the hook; see
 * Move_Start.
 */
float Knock_Apply(float frame, float clock, float show)
{
	float missed = FALSE;

	if (!knock_on)
		return FALSE;

	knock_window = clock - knock_base_clock;

	for (float i = 0; i < kick_count; i++)
	{
		if (kick_applied[i])
			continue;
		if (kick_due[i] > clock)
			continue;

		kick_applied[i] = TRUE;

		if (Knock_Land(i, frame, show))
			missed = TRUE;
	}

	if (!missed)
		return FALSE;

	if (Move_CanStart())
		return TRUE;

	// which cannot, and marks the replay as one that could not
	Move_Start();
	return FALSE;
}
