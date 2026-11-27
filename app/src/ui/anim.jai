// Animation helpers. Everything is driven by the frame's real dt, so motion
// looks the same at 60, 144 or 240 Hz.

// The app always animates, whatever Windows' "Show animations" setting says
// (the user's choice). The reduced-motion paths stay in the code, folded
// away at compile time; set this to true to bring them back.
reduced_motion :: false;

// A damped spring towards `target`. Feels physical: interrupting it mid-way
// keeps the velocity instead of jumping.
Spring :: struct {
    value:    float;
    velocity: float;
    target:   float;
}

spring_update :: (s: *Spring, dt: float, stiffness: float = 260, damping: float = 24) {
    if reduced_motion {
        s.value = approach(s.value, s.target, 30, dt);
        s.velocity = 0;
        return;
    }
    // Fixed sub-steps keep stiff springs stable at low frame rates.
    steps := cast(s32) ceil(dt / (1.0 / 240.0));
    step := dt / max(steps, 1);
    for 1..steps {
        force := (s.target - s.value) * stiffness - s.velocity * damping;
        s.velocity += force * step;
        s.value += s.velocity * step;
    }
}

spring_settled :: (s: Spring) -> bool {
    return abs(s.value - s.target) < 0.0005 && abs(s.velocity) < 0.001;
}

spring_snap :: (s: *Spring, v: float) { s.value = v; s.target = v; s.velocity = 0; }

// Exponential smoothing towards a target (frame-rate independent).
approach :: (current: float, target: float, rate: float, dt: float) -> float {
    return current + (target - current) * (1 - exp(-rate * dt));
}

ease_out_cubic :: (t: float) -> float { u := 1 - clamp(t, 0, 1); return 1 - u * u * u; }
ease_in_out    :: (t: float) -> float { t = clamp(t, 0, 1); return t * t * (3 - 2 * t); }
ease_out_back  :: (t: float) -> float {
    t = clamp(t, 0, 1);
    c1 :: 1.70158;
    c3 :: c1 + 1;
    u := t - 1;
    return 1 + c3 * u * u * u + c1 * u * u;
}

