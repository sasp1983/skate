extends CharacterBody3D

# =========================================================
# CONFIGURATION
# =========================================================
@export var turn_speed: float = 2.0
@export var camera_sensitivity: float = 2.0
@export var gravity: float = 60
@export var max_slope_angle: float = 90.0
@export var push_strength: float = 15.0
@export var skate_friction: float = 9.0
@export var max_skate_speed: float = 25.0
@export var min_jump_force: float = 10.0
@export var max_jump_force: float = 30.0
@export var max_jump_charge_time: float = 0.5

@export var bail_angle_threshold := 60.0
@export var bail_friction := 4.0
@export var bail_cooldown := 0.8
@export var bail_slide_threshold := 0.1

@export var max_slope_lean_deg := 25.0
@export var slope_lean_speed := 6.0

@export var push_lean_amount := 4.0
@export var turn_lean_amount := 6.0
@export var lean_smooth_speed := 6.0

@export var skate_push_distance := 0.5
@export var skate_push_outward := 0.3
@export var skate_push_time := 0.16
@export var skate_push_toe_angle := 9.0

# =========================================================
# NODES
# =========================================================
@onready var mesh: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D
@onready var camera_rig: Node3D = $CameraRig
@onready var lean_container: Node3D = $MeshRigContainer/LeanContainer
@onready var left_skate: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D/LeftSkate
@onready var right_skate: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D/RightSkate

# =========================================================
# STATE VARIABLES
# =========================================================
var grounded := false
var was_grounded := false

var cam_pitch := 0.0
var cam_yaw := 0.0
var cam_follow_timer := 0.0
var cam_follow_delay := 0.2
var cam_follow_speed := 2.0
var air_spin_speed := 8.0

var is_charging_jump := false
var jump_charge_timer := 0.0

var is_bailed := false
var bail_timer := 0.0
var last_velocity := Vector3.ZERO

var current_lean := 0.0
var target_lean := 0.0
var last_push_left := false

# =========================================================
# READY
# =========================================================
func _ready():
	floor_max_angle = deg_to_rad(max_slope_angle)
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_snap_length = 0.3
	floor_stop_on_slope = false

# =========================================================
# PHYSICS PROCESS
# =========================================================
func _physics_process(delta: float) -> void:
	was_grounded = grounded
	
	if is_bailed:
		_update_bail(delta)
	
	_update_camera(delta)
	_update_movement(delta)
	_update_jump(delta)
	_apply_slope_physics(delta)
	_update_body_lean(delta)
	
	move_and_slide()
	
	_check_landing_bail()
	
	grounded = is_on_floor()
	if not was_grounded and grounded:
		cam_follow_timer = cam_follow_delay

# =========================================================
# BAILE / SLIDING
# =========================================================
func _update_bail(delta: float) -> void:
	var horiz_vel = Vector3(last_velocity.x, 0, last_velocity.z)
	var speed = horiz_vel.length()

	if speed > 0.01:
		horiz_vel = horiz_vel.normalized() * max(speed - bail_friction * delta, 0)
		velocity.x = horiz_vel.x
		velocity.z = horiz_vel.z

	last_velocity = Vector3(velocity.x, 0, velocity.z)
	bail_timer -= delta

	if bail_timer <= 0 and speed <= bail_slide_threshold:
		_end_bail()

func _trigger_bail():
	if is_bailed:
		return

	is_bailed = true
	bail_timer = bail_cooldown
	last_velocity = velocity
	
	# Lay mesh sideways
	mesh.rotation_degrees.x = 90
	mesh.rotation_degrees.z = randf_range(-45, 45)

func _end_bail():
	is_bailed = false
	var rot = lean_container.rotation_degrees
	rot.x = 0
	rot.z = 0
	lean_container.rotation_degrees = rot

func _check_landing_bail():
	if was_grounded or is_bailed or not is_on_floor():
		return

	var horiz_vel = Vector3(velocity.x, 0, velocity.z)
	if horiz_vel.length() < 0.1:
		return

	var forward = -mesh.global_transform.basis.z.normalized()
	var angle_deg = rad_to_deg(acos(clamp(horiz_vel.normalized().dot(forward), -1.0, 1.0)))
	if angle_deg > bail_angle_threshold and angle_deg < (180 - bail_angle_threshold):
		_trigger_bail()

# =========================================================
# CAMERA
# =========================================================
func _update_camera(delta: float) -> void:
	var look_x = Input.get_action_strength("camera_left") - Input.get_action_strength("camera_right")
	var look_y = Input.get_action_strength("camera_down") - Input.get_action_strength("camera_up")

	cam_pitch = clamp(cam_pitch - look_y * camera_sensitivity * delta, deg_to_rad(-60), deg_to_rad(45))
	cam_yaw += look_x * camera_sensitivity * delta

	var mesh_yaw = mesh.rotation.y
	var yaw_diff = abs(angle_difference(cam_yaw, mesh_yaw))

	if grounded:
		cam_follow_timer = cam_follow_timer + delta if yaw_diff > 0.1 else 0.0
		if cam_follow_timer >= cam_follow_delay:
			cam_yaw = lerp_angle(cam_yaw, mesh_yaw, cam_follow_speed * delta)
	else:
		cam_follow_timer = 0.0

	camera_rig.rotation = Vector3(cam_pitch, cam_yaw, 0)

# =========================================================
# MOVEMENT
# =========================================================
func _update_movement(delta: float) -> void:
	var input_vec = Vector2(
		Input.get_action_strength("move_right") - Input.get_action_strength("move_left"),
		Input.get_action_strength("move_backward") - Input.get_action_strength("move_forward")
	)

	if is_on_floor():
		_handle_ground_rotation(input_vec, delta)
	else:
		_handle_air_rotation(input_vec, delta)

	_handle_skate_physics(delta)

func _handle_ground_rotation(input_vec: Vector2, delta: float) -> void:
	if input_vec.length() < 0.1:
		return
	input_vec = input_vec.normalized()
	var cam_basis = camera_rig.global_transform.basis
	var steer_dir = (-cam_basis.z * input_vec.y + cam_basis.x * input_vec.x).normalized()
	var target_rot = atan2(steer_dir.x, steer_dir.z) + PI
	mesh.rotation.y = lerp_angle(mesh.rotation.y, target_rot, turn_speed * delta)

	# Calculate turn lean
	var _forward = -mesh.global_transform.basis.z.normalized()
	var right = mesh.global_transform.basis.x.normalized()
	var vel = Vector3(velocity.x, 0, velocity.z)
	var turn_lean = clamp(vel.dot(right) * 0.8, -turn_lean_amount, turn_lean_amount)
	target_lean = turn_lean + target_lean

func _handle_air_rotation(input_vec: Vector2, delta: float) -> void:
	if abs(input_vec.x) > 0.1:
		mesh.rotation.y += -input_vec.x * air_spin_speed * delta

# =========================================================
# SKATE PUSHING & FRICTION
# =========================================================
func _handle_skate_physics(delta: float) -> void:
	if not is_on_floor() or is_bailed:
		return

	var forward = -mesh.global_transform.basis.z.normalized()
	var right = mesh.global_transform.basis.x.normalized()
	var vel = Vector3(velocity.x, 0, velocity.z)
	var forward_speed = vel.dot(forward)
	var sideways_speed = vel.dot(right)

	if Input.is_action_just_pressed("ui_accept"):
		forward_speed += push_strength
		_animate_skate_push()

	sideways_speed = move_toward(sideways_speed, 0.0, skate_friction * 4.0 * delta)
	forward_speed = move_toward(forward_speed, 0.0, skate_friction * 0.4 * delta)
	forward_speed -= abs(sideways_speed) * 0.5 * delta
	forward_speed = clamp(forward_speed, -max_skate_speed, max_skate_speed)

	# Update velocity
	var new_vel = forward * forward_speed + right * sideways_speed
	velocity.x = new_vel.x
	velocity.z = new_vel.z

func _animate_skate_push():
	var pushing_left = !last_push_left
	var skate = left_skate if pushing_left else right_skate
	last_push_left = pushing_left

	var start_pos = skate.transform.origin
	var start_rot = skate.rotation_degrees

	var back_offset = skate.transform.basis.z * skate_push_distance
	var outward_offset = -skate.transform.basis.x.normalized() * (skate_push_outward if pushing_left else -skate_push_outward)
	var target_pos = start_pos + back_offset + outward_offset

	var target_rot = start_rot + Vector3(0, skate_push_toe_angle if pushing_left else -skate_push_toe_angle, 0)

	var tween = create_tween()
	tween.tween_property(skate, "transform:origin", target_pos, skate_push_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(skate, "rotation_degrees", target_rot, skate_push_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(skate, "transform:origin", start_pos, skate_push_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(skate, "rotation_degrees", start_rot, skate_push_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	target_lean += push_lean_amount if pushing_left else -push_lean_amount

	#=========================================================
	#BODY LEAN (Slope + push/turn)
	#=========================================================
func _update_body_lean(delta: float) -> void:
	if is_bailed:
		# If bailed, mesh is already rotated; skip leaning
		return

	var rot = lean_container.rotation_degrees

	if is_on_floor():
		# Get the slope normal
		var normal = get_floor_normal()

		# Compute slope angle relative to world up
		var slope_angle = acos(clamp(normal.dot(Vector3.UP), -1.0, 1.0))

		# Tilt forward when going downhill, backward when uphill
		# Sign based on dot with forward
		var forward = -global_transform.basis.z.normalized()
		var lean_sign = -1.0 if forward.dot(normal.cross(Vector3.RIGHT)) > 0 else 1.0

		# Clamp to max lean degrees
		rot.x = clamp(rad_to_deg(slope_angle) * lean_sign, -max_slope_lean_deg, max_slope_lean_deg)
	else:
		# Airborne: reset slope lean
		rot.x = 0

	# Keep Z rotation for push/turn lean
	rot.z = current_lean

	# Apply directly to lean container (visual only!)
	lean_container.rotation_degrees = rot

# =========================================================
# JUMPING
# =========================================================
func _update_jump(delta: float):
	if is_on_floor():
		if velocity.y < 0:
			velocity.y = 0
		if Input.is_action_just_pressed("jump"):
			is_charging_jump = true
			jump_charge_timer = 0.0
		if is_charging_jump and Input.is_action_pressed("jump"):
			jump_charge_timer = min(jump_charge_timer + delta, max_jump_charge_time)
		if is_charging_jump and Input.is_action_just_released("jump"):
			var t = jump_charge_timer / max_jump_charge_time
			velocity.y = lerp(min_jump_force, max_jump_force, t)
			is_charging_jump = false
	else:
		is_charging_jump = false
		jump_charge_timer = 0.0
		velocity.y -= gravity * delta

# =========================================================
# SLOPE PHYSICS
# =========================================================
func _apply_slope_physics(delta: float) -> void:
	if not is_on_floor():
		return

	var normal = get_floor_normal()
	var gravity_vec = Vector3.DOWN * gravity

	# Project gravity along the slope plane
	var slope_force = gravity_vec.slide(normal)

	# Only affect horizontal velocity, preserve vertical motion
	velocity.x += slope_force.x * delta
	velocity.z += slope_force.z * delta

	# Optional: clamp max horizontal speed to avoid runaway downhill acceleration
	var horiz_vel = Vector3(velocity.x, 0, velocity.z)
	if horiz_vel.length() > max_skate_speed:
		horiz_vel = horiz_vel.normalized() * max_skate_speed
		velocity.x = horiz_vel.x
		velocity.z = horiz_vel.z
