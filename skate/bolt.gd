extends CharacterBody3D

# ============================================
# EXPORTS - Movement & Physics
# ============================================
@export var turn_speed: float = 2.0
@export var camera_sensitivity: float = 2.0
@export var gravity: float = 40.0
@export var max_slope_angle: float = 85.0

@export var push_strength: float = 15.0
@export var skate_friction: float = 10.0
@export var max_skate_speed: float = 25.0

@export var min_jump_force: float = 10.0
@export var max_jump_force: float = 20.0
@export var max_jump_charge_time: float = 0.5

# ============================================
# EXPORTS - Bail Mechanics
# ============================================
@export var bail_angle_threshold: float = 60.0
@export var bail_friction: float = 4.0
@export var bail_cooldown: float = 0.8
@export var bail_slide_threshold: float = 0.1


# ============================================
# EXPORTS - Procedural Animation
# ============================================
@export var skate_push_distance: float = 0.50
@export var skate_push_outward: float = 0.30
@export var skate_push_time: float = 0.16
@export var skate_push_toe_angle: float = 9.0

# ============================================
# EXPORTS - Camera
# ============================================
@export var cam_follow_delay: float = 0.2
@export var cam_follow_speed: float = 2.0
@export var air_spin_speed: float = 8.0

# ============================================
# NODE REFERENCES
# ============================================
@onready var mesh: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D
@onready var camera_rig: Node3D = $CameraRig
@onready var left_skate: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D/LeftSkate
@onready var right_skate: Node3D = $MeshRigContainer/LeanContainer/MeshInstance3D/RightSkate
@onready var mesh_container: Node3D = $MeshRigContainer
@onready var lean_container: Node3D = $MeshRigContainer/LeanContainer

# ============================================
# STATE - Movement & Physics
# ============================================
var grounded: bool = false
var was_grounded: bool = false

var velocity_cache: Vector3 = Vector3.ZERO

# ============================================
# STATE - Bail
# ============================================
var is_bailed: bool = false
var bail_timer: float = 0.0
var last_velocity: Vector3 = Vector3.ZERO

# ============================================
# STATE - Jumping
# ============================================
var is_charging_jump: bool = false
var jump_charge_timer: float = 0.0

# ============================================
# STATE - Camera
# ============================================
var cam_pitch: float = 0.0
var cam_yaw: float = 0.0
var cam_follow_timer: float = 0.0

# ============================================
# STATE - Animation
# ============================================
var last_push_left: bool = false
# ============================================
# INITIALIZATION
# ============================================
func _ready() -> void:
	floor_max_angle = deg_to_rad(max_slope_angle)
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_snap_length = 1.0
	floor_stop_on_slope = false

# ============================================
# MAIN LOOP
# ============================================
func _physics_process(delta: float) -> void:
	was_grounded = grounded
	
	if is_bailed:
		_update_bail_state(delta)
	else:
		_update_camera(delta)
		_update_movement(delta)
		_update_jump(delta)
		_apply_slope_physics(delta)	
	move_and_slide()
	
	_check_bail_landing(delta)
	
	grounded = is_on_floor()
	if not was_grounded and grounded:
		cam_follow_timer = cam_follow_delay

# ============================================
# BAIL STATE
# ============================================
func _update_bail_state(delta: float) -> void:
	var horiz = Vector3(last_velocity.x, 0, last_velocity.z)
	var speed = horiz.length()
	
	if speed > 0.01:
		speed = max(speed - bail_friction * delta, 0)
		horiz = horiz.normalized() * speed
	
	velocity.x = horiz.x
	velocity.z = horiz.z
	last_velocity = Vector3(velocity.x, 0, velocity.z)
	
	bail_timer -= delta
	if bail_timer <= 0.0 and speed <= bail_slide_threshold:
		_recover_from_bail()

func _recover_from_bail() -> void:
	is_bailed = false
	mesh.rotation_degrees = Vector3(0, mesh.rotation_degrees.y, 0)

func _trigger_bail() -> void:
	if is_bailed:
		return
	
	is_bailed = true
	bail_timer = bail_cooldown
	last_velocity = velocity
	mesh.rotation_degrees.x = 90
	mesh.rotation_degrees.z = randf_range(-45, 45)

func _check_bail_landing(delta: float) -> void:
	if was_grounded or is_bailed or not is_on_floor():
		return
	
	var horiz_vel = Vector3(velocity.x, 0, velocity.z)
	var speed = horiz_vel.length()
	
	if speed <= 0.1:
		return
	
	var forward = -mesh.global_transform.basis.z.normalized()
	var angle_deg = rad_to_deg(acos(clamp(horiz_vel.normalized().dot(forward), -1.0, 1.0)))
	
	if angle_deg > bail_angle_threshold and angle_deg < (180 - bail_angle_threshold):
		_trigger_bail()

# ============================================
# CAMERA
# ============================================
func _update_camera(delta: float) -> void:
	var look_x = Input.get_action_strength("camera_left") - Input.get_action_strength("camera_right")
	var look_y = Input.get_action_strength("camera_down") - Input.get_action_strength("camera_up")
	
	cam_pitch -= look_y * camera_sensitivity * delta
	cam_pitch = clamp(cam_pitch, deg_to_rad(-60), deg_to_rad(45))
	cam_yaw += look_x * camera_sensitivity * delta
	
	_update_camera_follow(delta)
	camera_rig.rotation = Vector3(cam_pitch, cam_yaw, 0)

func _update_camera_follow(delta: float) -> void:
	var mesh_yaw = mesh.rotation.y
	var yaw_diff = abs(angle_difference(cam_yaw, mesh_yaw))
	
	if grounded:
		cam_follow_timer = cam_follow_timer + delta if yaw_diff > 0.1 else 0.0
		if cam_follow_timer >= cam_follow_delay:
			cam_yaw = lerp_angle(cam_yaw, mesh_yaw, cam_follow_speed * delta)
	else:
		cam_follow_timer = 0.0

# ============================================
# MOVEMENT
# ============================================
func _update_movement(delta: float) -> void:
	if not is_on_floor():
		_handle_air_movement(delta)
		return
	
	_handle_steering(delta)
	_apply_skating_physics(delta)

func _handle_steering(delta: float) -> void:
	var lx = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	var ly = Input.get_action_strength("move_backward") - Input.get_action_strength("move_forward")
	var input_vec = Vector2(lx, ly)
	
	if input_vec.length() <= 0.1:
		return
	
	input_vec = input_vec.normalized()
	var cam_basis = camera_rig.global_transform.basis
	var cam_forward = -cam_basis.z
	var cam_right = cam_basis.x
	var steer_dir = (cam_forward * -input_vec.y + cam_right * input_vec.x).normalized()
	
	var target_rot = atan2(steer_dir.x, steer_dir.z) + PI
	mesh.rotation.y = lerp_angle(mesh.rotation.y, target_rot, turn_speed * delta)

func _handle_air_movement(delta: float) -> void:
	var lx = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	if abs(lx) > 0.1:
		mesh.rotation.y += -lx * air_spin_speed * delta

func _apply_skating_physics(delta: float) -> void:
	var forward = -mesh.global_transform.basis.z.normalized()
	var right = mesh.global_transform.basis.x.normalized()
	var vel = Vector3(velocity.x, 0, velocity.z)
	
	var forward_speed = vel.dot(forward)
	var sideways_speed = vel.dot(right)
	
	if Input.is_action_just_pressed("ui_accept"):
		forward_speed += push_strength
		_animate_skate_push()
	
	var sideways_friction = skate_friction * 3.0
	sideways_speed = move_toward(sideways_speed, 0.0, sideways_friction * delta)
	
	var forward_friction = skate_friction * 0.4
	forward_speed = move_toward(forward_speed, 0.0, forward_friction * delta)
	
	forward_speed -= abs(sideways_speed) * 0.5 * delta
	forward_speed = clamp(forward_speed, -max_skate_speed, max_skate_speed)
	
	vel = forward * forward_speed + right * sideways_speed
	velocity.x = vel.x
	velocity.z = vel.z

func _animate_skate_push() -> void:
	var pushing_left = !last_push_left
	var skate = left_skate if pushing_left else right_skate
	last_push_left = pushing_left
	
	var start_pos = skate.transform.origin
	var start_rot = skate.rotation_degrees
	
	var back_offset = skate.transform.basis.z * skate_push_distance
	var outward_dir = -skate.transform.basis.x.normalized()
	var outward_offset = outward_dir * (skate_push_outward if pushing_left else -skate_push_outward)
	var target_pos = start_pos + back_offset + outward_offset
	
	var toe_angle = skate_push_toe_angle if pushing_left else -skate_push_toe_angle
	var target_rot = start_rot + Vector3(0, toe_angle, 0)
	
	var tween = create_tween()
	tween.tween_property(skate, "transform:origin", target_pos, skate_push_time)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(skate, "rotation_degrees", target_rot, skate_push_time)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(skate, "transform:origin", start_pos, skate_push_time)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(skate, "rotation_degrees", start_rot, skate_push_time)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)


# ============================================
# JUMPING
# ============================================
func _update_jump(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= gravity * delta
		return
	
	if velocity.y < 0:
		velocity.y = 0
	
	if Input.is_action_just_pressed("jump"):
		is_charging_jump = true
		jump_charge_timer = 0.0
	
	if is_charging_jump:
		if Input.is_action_pressed("jump"):
			jump_charge_timer = min(jump_charge_timer + delta, max_jump_charge_time)
		else:
			_execute_jump()

func _execute_jump() -> void:
	var t = jump_charge_timer / max_jump_charge_time
	velocity.y = lerp(min_jump_force, max_jump_force, t)
	is_charging_jump = false

	
func _apply_slope_physics(delta: float) -> void:
	if not is_on_floor():
		return

	var normal = get_floor_normal()

	# Gravity projected onto the slope (Session-style)
	var slope_gravity = Vector3.DOWN.slide(normal)
	
	# Only affect horizontal movement
	slope_gravity.y = 0

	# Reduce strength so it feels like wheels, not falling
	var slope_strength = gravity * 0.35   # 🔥 Tune 0.2–0.5a

	velocity.x += slope_gravity.x * slope_strength * delta
	velocity.z += slope_gravity.z * slope_strength * delta
