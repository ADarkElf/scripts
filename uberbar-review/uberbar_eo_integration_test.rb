require 'date'
require 'fileutils'
require 'minitest/autorun'
require 'ostruct'
require 'rexml/document'
require 'tmpdir'
require 'timeout'
require 'zlib'
require_relative '../lib/util/util'
require_relative '../lib/webui'
require_relative '../lib/api/webui'

ROOT = File.expand_path('..', __dir__)
SOURCE = File.read(File.join(ROOT, 'scripts', 'uberbar_eo.lic'))
BASELINE = File.read(File.join(__dir__, 'uberbar_eo_v210_baseline.rb'))
LICH_VERSION = '5.25.1'
LIB_DIR = File.join(ROOT, 'lib')
DATA_DIR = Dir.mktmpdir('uberbar-integration-')
SCRIPT_DIR = File.join(DATA_DIR, 'scripts')
Minitest.after_run { FileUtils.remove_entry(DATA_DIR) }
FileUtils.mkdir_p(SCRIPT_DIR)
png_chunk = ->(type, data) { [data.bytesize].pack('N') + type + data + [Zlib.crc32(type + data)].pack('N') }
pixels = ("\x00".b * (1060 * 4 + 1)) * 1484
File.binwrite(File.join(SCRIPT_DIR, 'customuberbarwebuidoll.png'),
              "\x89PNG\r\n\x1a\n".b + png_chunk.call('IHDR', [1060, 1484, 8, 6, 0, 0, 0].pack('NNCCCCC')) +
              png_chunk.call('IDAT', Zlib::Deflate.deflate(pixels)) + png_chunk.call('IEND', ''.b))

def respond(message) = $messages << message
def echo(message) = respond(message)
def put(command) = $commands << command
def _respond(xml) = $native_saga << xml
def no_kill_all; end
def no_pause_all; end
def hide_me; end
def silence_me; end
def before_dying(&cleanup) = ($cleanup = cleanup)
def checkrt = $roundtimes[0]
def checkcastrt = $roundtimes[1]
def wait_while
  return if $native_tick.nil?

  tick = $native_tick
  $native_tick += 1
  return if tick.zero?
  if tick == 2 && $heal_saga_wound
    XMLData.injuries = ''
    Wounds.leftArm = 0
    return
  end
  raise StopIteration if tick > 1

  XMLData.injuries = 'left arm wounded'
  Wounds.leftArm = 2
  Char.health = 100
  $rt_updates&.each do |roundtimes|
    $roundtimes = roundtimes
    yield
  end
end

class Integer
  def integer? = true
end

module Lich::Messaging
  def self.mono(text) = respond(text)
  def self.xml_encode(text) = text
end

module Lich::Util
  def self.capture_command(command, *, **)
    $commands << command
    defaults = command == 'exp' ? ['Level: 100 Fame: 100', 'Experience: 2400 Field Exp: 200/1000',
      'Exp to next TP: 100 Exp to next ATP: 25,852', 'PTPs/MTPs: 1/2 ATPs: 76',
      "You currently are enlightened, earning +50% base experience until #{(Date.today + 2).strftime('%m/%d/%Y')} at 11:13 elven time standard."] : []
    lines, complete = $reports.fetch(command, [defaults, true])
    $forwarded = lines.filter_map { |line| DownstreamHook.filters.values.reduce("#{line}\n") { |chunk, filter| chunk && filter.call(chunk) } }
    OpenStruct.new(lines: lines, complete?: complete)
  end
end

module SubScript
  def self.start(parent:, quiet:, &work)
    raise 'poll has no owner' unless parent.equal?(Script.current) && quiet

    work.call
    OpenStruct.new(running?: false)
  end
end

module DownstreamHook
  def self.filters = (@filters ||= {})
  def self.add(name, filter, **) = filters[name] = filter
  def self.remove(name) = filters.delete(name)
end

class UserVarStore < OpenStruct
  def save; end
end
UserVars = UserVarStore.new
CharSettings = {}
def CharSettings.active_scope = 'GSIV:Replay'

module Settings
  def self.get_scoped_setting(scope, key, script_name:)
    raise 'wrong settings scope' unless [scope, key, script_name] == ['GSIV:Replay', :settings, 'uberbar_webui']

    $standalone_settings
  end
end

XMLData = OpenStruct.new(game: 'GSIV', mind_text: 'Clear', mind_value: 0, stance_text: 'defensive',
                         stance_value: 100, encumbrance_text: 'None', encumbrance_value: 0)
Experience = OpenStruct.new(axp: 1000, txp: 9_000_000, fxp_current: 200, fxp_max: 1000)
Stats = OpenStruct.new(level: 100, prof: 'Wizard', profession: 'Wizard')
Char = OpenStruct.new(name: 'Replay', health: 150, max_health: 150, mana: 80, max_mana: 100,
                      stamina: 50, max_stamina: 80, spirit: 10, max_spirit: 10)
%i[health mana stamina spirit].each do |vital|
  Char.define_singleton_method("percent_#{vital}") { public_send(vital) * 100 / public_send("max_#{vital}") }
end
Resources = OpenStruct.new(weekly: 400, total: 200, voln_favor: 50)
Society = OpenStruct.new(status: 'None')
Wounds = OpenStruct.new
Scars = OpenStruct.new
WoundKeys = %i[nsys leftArm rightArm leftLeg rightLeg head rightFoot leftFoot rightHand leftHand rightEye leftEye back neck chest abdomen]
Room = OpenStruct.new(current: OpenStruct.new(id: 228))
class Spell
  def self.[](_) = OpenStruct.new(known?: true)
end
module Script
  def self.running?(name) = $running.include?(name)
  def self.current = $owner
end

class UberBarIntegrationTest < Minitest::Test
  def setup
    $frontend = 'wrayth'
    $owner = OpenStruct.new(vars: [nil], name: 'uberbar_eo')
    $messages = []
    $commands = []
    $native_saga = []
    $native_tick = nil
    $heal_saga_wound = false
    $roundtimes = [0, 0]
    $rt_updates = nil
    $standalone_settings = nil
    $running = []
    $reports = {}
    $forwarded = []
    CharSettings.clear
    UserVars.uberbar_xp_per_day = 100
    UserVars.uberbar_day = Time.now.day
    XMLData.next_level_text = '2400 experience'
    XMLData.next_level_value = 4
    XMLData.injuries = ''
    XMLData.indicator = {}
    Experience.axp = 1000
    Society.status = 'None'
    Char.health = 150
    WoundKeys.each { |key| Wounds[key] = 0; Scars[key] = 0 }
  end

  def launch(*args)
    $owner.vars = [nil, *args]
    eval(SOURCE, TOPLEVEL_BINDING, 'uberbar_eo.lic')
  end

  def test_wrayth_xml_matches_original_with_and_without_voln
    launch('help')
    eval(BASELINE, TOPLEVEL_BINDING, 'uberbar_eo_v210_baseline.rb') unless defined?(OriginalUberBar)
    dimensions = { buffer_x: 3, buffer_y: 3, bar_width: 186, resource_width: 100, element_height: 15 }
    ['None', 'Order of Voln'].each do |society|
      Society.status = society
      Wounds.leftArm = 0
      old = UberBarEO.calculate_wounds_hash
      before = OriginalUberBar.create_ui_builders(dimensions, UberBarEO.new_experience_state,
                                                   UberBarEO.new_ascension_state, {})
      after = UberBarEO.create_ui_builders(dimensions, UberBarEO.new_experience_state, UberBarEO.new_ascension_state, {})
      assert_equal OriginalUberBar.build_initial_ui(before, old), UberBarEO.build_initial_ui(after, old)
      XMLData.injuries = 'left arm'
      Wounds.leftArm = 2
      assert_equal OriginalUberBar.check_injury_changes({}, old.dup, before),
                   UberBarEO.check_injury_changes({}, old.dup, after)
    end
  end

  def test_saga_native_launch_updates_vitals_wounds_and_experience_bonus
    $frontend = 'saga'
    $native_tick = 0
    Society.status = 'Order of Voln'
    Scars.head = 1
    launch
    first, update = $native_saga
    assert_includes first, "id='ubfavor'"
    assert_includes first, 'Injuries: None'
    assert_includes first, "value='Head 1' cmd='cure head'"
    refute_includes first, 'InjuriesPanel'
    assert_includes update, "value='Left arm 2' cmd='cure left arm'"
    assert_includes update, "id='health' value='66'"
    startup = REXML::Document.new("<root>#{first}</root>")
    dialog = startup.root.elements['openDialog']
    id = dialog.attributes['id']
    assert_equal 'UberBarSaga', id
    assert_equal id, dialog.attributes['target']
    assert_equal id, dialog.elements['dialogData'].attributes['id']
    assert_equal id, REXML::Document.new(update).root.attributes['id']
    $cleanup.call
    assert_equal "<closeDialog id='#{id}'/>", $native_saga.last
  end

  def test_saga_healing_removes_only_the_link_for_the_healed_wound
    $frontend = 'saga'
    $native_tick = 0
    $heal_saga_wound = true
    Scars.head = 1
    Wounds.rightEye = 3
    launch
    wounded = REXML::Document.new($native_saga[1]).root
    healed = REXML::Document.new($native_saga[2]).root
    assert_equal 't', healed.attributes['clear']
    assert_equal ['cure left arm', 'cure right eye', 'cure head'],
                 wounded.get_elements('link').map { |link| link.attributes['cmd'] }
    assert_equal ['cure right eye', 'cure head'], healed.get_elements('link').map { |link| link.attributes['cmd'] }
    assert_equal 'ubscars_head', healed.elements["label[@id='ubbonuses']"].attributes['anchor_top']
  end

  def test_settings_migrate_with_native_precedence_and_keep_webui_flags
    CharSettings[:settings] = { 'display-room' => false, 'webui-scale' => 2.0 }
    $standalone_settings = { 'display-room' => true, 'auto-resize' => false, 'scale' => 1.25,
                             'background' => '#301216', 'window' => { 'width' => 315, 'height' => 450 } }
    launch('webui', 'list')
    assert_equal [false, 2.0, false, '#301216'], UberBarEO.settings.values_at('display-room', 'scale', 'auto-resize', 'background')
    launch('--webui-scale=1.5', '--display-bonuses=off')
    assert_equal [1.5, false, {}], CharSettings[:settings].values_at('scale', 'display-bonuses', 'window')
    launch('webui', '--scale=2.0', '--background=black')
    assert_equal 1.5, CharSettings[:settings]['scale']
    launch('--display-silver=off')
    assert_equal false, CharSettings[:settings]['display-silver']
  end

  def test_shared_xp_does_not_repeat_the_ascension_delta
    launch('help')
    states = [UberBarEO.new_character_state, UberBarEO.new_experience_state, UberBarEO.new_ascension_state]
    tick = ->(first) do
      states[1][:current_time] = Time.now
      UberBarEO.check_experience_changes(*states, true, first, UberBarEO::WebUI::NULL_BUILDERS)
    end
    XMLData.next_level_text = '2,400 experience'
    tick.call(true)
    assert_equal '100 until TP', states[1][:text]
    XMLData.next_level_text = '2,450 experience'
    Experience.axp += 30
    tick.call(false)
    assert_equal 180, UserVars.uberbar_xp_per_day
    XMLData.next_level_text = '2,460 experience'
    tick.call(false)
    tick.call(false)
    assert_equal 190, UserVars.uberbar_xp_per_day
  end

  def test_saga_roundtimes_update_independently_even_while_moving
    $frontend = 'saga'
    $native_tick = 0
    $running = ['go2']
    $roundtimes = [2.2, 4.8]
    $rt_updates = [[1.2, 3.8], [0, 2.1], [0, 0]]
    launch
    assert_includes $native_saga[0], "value='RT 3s  |  Cast RT 5s'"
    assert_includes $native_saga[0], "anchor_top='ubroundtime'"
    assert_includes $native_saga[1], "value='RT 2s  |  Cast RT 4s'"
    assert_includes $native_saga[2], "value='RT Ready  |  Cast RT 3s'"
    assert_includes $native_saga[3], "value='RT Ready  |  Cast RT Ready'"
  end

  def test_webui_setup_uses_the_same_settings_and_honors_disabled_presentation
    $frontend = 'wizard'
    CharSettings[:settings] = { 'scale' => 1.0, 'window' => { 'width' => 220, 'height' => 440 } }
    with_method(Lich::WebUI, :presentation_enabled?, -> { false }) { launch('webui', 'setup') }
    assert $messages.any? { |message| message.include?('presentation is disabled') }

    edit = lambda do |**options|
      assert options[:fields].any? { |field| field[:key] == 'display-bonuses' }
      assert_equal 1.0, options[:values]['scale']
      options[:values].merge('scale' => 1.25, 'on-top' => true, 'background' => '#181820')
    end
    with_method(Lich::WebUI, :presentation_enabled?, -> { true }) do
      with_method(Lich::WebUI::SettingsForm, :edit, edit) { launch('webui', 'setup') }
    end
    assert_equal [1.25, true, '#181820', {}], CharSettings[:settings].values_at('scale', 'on-top', 'background', 'window')
  end

  def test_webui_launch_resize_background_cure_and_close
    $frontend = 'saga'
    launch('help')
    service = Object.new
    def service.register_files(*) = '/files/replay/'
    page = OpenStruct.new(owner: $owner, id: 'uberbar')
    with_method(Lich::WebUI, :presentation_enabled?, -> { true }) do
      with_method(Lich::WebUI, :service, -> { service }) do
        with_method(Lich::WebUI, :close, ->(p) { assert_same page, p }) do
          with_method(Lich::API, :webui_page, ->(**options, &render) { @page_options = options; @render = render; page }) do
            with_method(Lich::API, :webui_start, -> { true }) do
              with_method(Lich::API, :webui_refresh, ->(_page) { render_webui }) do
                with_method(Lich::WebUI, :open, ->(page:, geometry:) { drive_browser_callbacks(page) }) { launch('webui') }
              end
            end
          end
        end
      end
    end
    assert_includes $commands, 'cure head'
    assert_equal '#000000', CharSettings[:settings]['background']
    assert_equal({ 'width' => 350, 'height' => 520, 'position' => [20, 30] }, CharSettings[:settings]['window'])
    assert_equal [350, 520], UberBarEO::WebUI.model[:window]
    assert_empty $native_saga
    $cleanup.call
    assert_empty $native_saga
  end

  def test_webui_vital_countdowns_use_lone_cast_timer_and_clear_on_expiry
    launch('help')
    webui = UberBarEO::WebUI
    webui.instance_variable_set(:@asc, UberBarEO.new_ascension_state)
    webui.instance_variable_set(:@exp, UberBarEO.new_experience_state)
    $roundtimes = [0, 1.1]
    rendered = webui.layers(webui.snapshot, {}).filter_map { |layer| layer[:text] }
    assert_equal ['RT', 'Ready', 'CAST RT', '2s'], rendered.grep(/\A(?:RT|CAST RT|Ready|2s)\z/)
    $roundtimes = [0, 0]
    rendered = webui.layers(webui.snapshot, {}).filter_map { |layer| layer[:text] }
    assert_equal ['RT', 'Ready', 'CAST RT', 'Ready'], rendered.grep(/\A(?:RT|CAST RT|Ready)\z/)
  end

  def test_webui_keeps_ticking_while_exp_capture_is_blocked
    worker = nil
    release = Queue.new
    capture_waiting = Queue.new
    close = nil
    frames = []
    service = Object.new
    def service.register_files(*) = '/files/replay/'
    page = OpenStruct.new(owner: $owner, id: 'uberbar')
    batch = [
      [SubScript, :start, ->(parent:, quiet:, &work) {
        assert_same $owner, parent
        assert quiet
        worker = Thread.new(&work)
        OpenStruct.new.tap { |status| status.define_singleton_method(:running?) { worker.alive? } }
      }],
      [Lich::Util, :capture_command, ->(command, *, **) {
        if command == 'exp'
          $roundtimes = [3, 2]
          capture_waiting << true
          release.pop
        end
        OpenStruct.new(lines: [], complete?: false)
      }],
      [Lich::WebUI, :presentation_enabled?, -> { true }],
      [Lich::WebUI, :service, -> { service }],
      [Lich::WebUI, :close, ->(_) {}],
      [Lich::WebUI, :open, ->(page:, geometry:) { true }],
      [Lich::API, :webui_page, ->(**options, &_) { close = options[:on][:close]; page }],
      [Lich::API, :webui_start, -> { true }],
      [Lich::API, :webui_refresh, ->(_) {
        current = UberBarEO::WebUI.model.fetch(:roundtimes)
        frames << current
        if current == [3, 2]
          assert capture_waiting.pop(timeout: 0.5)
          assert worker.alive?
          $roundtimes = [0, 0]
        elsif frames.include?([3, 2])
          assert worker.alive?
          release << true
          close.call
        end
      }]
    ]
    run = batch.reverse.reduce(-> { launch('webui') }) do |call, (target, method, replacement)|
      -> { with_method(target, method, replacement, &call) }
    end
    Timeout.timeout(4) { run.call }
    assert_equal [[0, 0], [3, 2], [0, 0]], frames
  ensure
    release << true if release
    worker&.join(2)
  end

  def test_fixed_webui_scale_replaces_legacy_size_but_keeps_position
    launch('webui', '--auto-resize=off', '--scale=2')
    service = Object.new
    def service.register_files(*) = '/files/replay/'
    store = Object.new
    def store.read(*) = { width: 230, height: 310, position: [30, 40] }
    page = OpenStruct.new(owner: $owner, id: 'uberbar')
    batch = [
      [Lich::WebUI, :presentation_enabled?, -> { true }],
      [Lich::WebUI, :service, -> { service }],
      [Lich::WebUI, :window_geometry_store, -> { store }],
      [Lich::WebUI, :close, ->(_) {}],
      [Lich::WebUI, :open, ->(page:, geometry:) {
        assert_equal 400, geometry[:width]
        assert_equal [30, 40], geometry[:position]
        false
      }],
      [Lich::API, :webui_page, ->(**options, &_) { assert options[:on][:configure]; page }],
      [Lich::API, :webui_start, -> { true }],
      [Lich::API, :webui_refresh, ->(_) {}]
    ]
    run = batch.reverse.reduce(-> { launch('webui') }) do |call, (target, method, replacement)|
      -> { with_method(target, method, replacement, &call) }
    end
    run.call
  end

  def test_uberbar_filters_report_lines_and_keeps_scroll_on_incomplete_exp
    launch('help')
    expiry = Time.now + 3600
    state = { exp_scroll: [50, expiry] }
    reports = Queue.new
    unrelated = "<dialogData id='expr'><progressBar id='mindState' value='17'/></dialogData>"
    prompt = "<prompt time='17'>&gt;</prompt>"
    experience = ['Level: 100 Fame: 100', '', 'Experience: 2400 Field Exp: 200/1000',
                  unrelated, 'An unrelated creature arrives.', 'PTPs/MTPs: 1/2 ATPs: 76',
                  "Your mind can't take much more of this!  You must rest!",
                  'You feel a strange sense of serenity and find that you are able to reflect on recent events with uncommon clarity.',
                  'You feel a heightened understanding of events around you.']
    $reports['exp'] = [experience, false]
    reports << UberBarEO.check_experience(bonuses: true)
    refute UberBarEO.receive_periodic_report(state, reports)
    assert_equal [50, expiry], state[:exp_scroll]
    assert_equal ["#{unrelated}\n", "An unrelated creature arrives.\n"], $forwarded
    assert_empty DownstreamHook.filters

    $reports['exp'] = [experience + ["#{prompt}#{unrelated}"], true]
    reports << UberBarEO.check_experience(bonuses: true)
    assert UberBarEO.receive_periodic_report(state, reports)
    assert_nil state[:exp_scroll]
    assert_equal 76, state[:total_points]
    assert_equal "#{unrelated}\n", $forwarded.last

    health = 'Health: 90/<pushBold/>100<popBold/> Mana: 40/50 Stamina: 60/70 Spirit: 10/10'
    $reports['resource'] = [[health, '', unrelated, 'Motes of Tranquility: 3/50,000 (Weekly) 4/200,000 (Total)', prompt], true]
    UberBarEO.capture_report('resource', UberBarEO::RESOURCE_REPORT_START, UberBarEO::RESOURCE_REPORT_LINE)
    assert_equal ["#{unrelated}\n"], $forwarded
    assert_empty DownstreamHook.filters
  end

  def test_experience_scroll_chip_shows_actual_percentage
    launch('help')
    date = (Date.today + 2).strftime('%m/%d/%Y')
    [50, 100].each do |percent|
      line = "You currently are enlightened, earning +#{percent}% base experience until #{date} at 14:16 elven time standard."
      $reports['exp'] = [['Level: 100 Fame: 100', 'Experience: 2400 Field Exp: 200/1000',
                          'PTPs/MTPs: 1/2 ATPs: 76', line, "<prompt time='17'>&gt;</prompt>"], true]
      report = UberBarEO.check_experience(bonuses: true)
      assert_equal percent, report.fetch(:exp_scroll).first
      assert_equal ["#{percent}%", true], UberBarEO::WebUI.exp_bonuses(report[:exp_scroll]).assoc(:scroll).values_at(1, 2)
      assert_empty $forwarded
    end
  end

  def test_custom_doll_rejects_wrong_dimensions_and_invalid_png
    launch('help')
    art = UberBarEO::WebUI::Art
    Dir.mktmpdir('uberbar-doll-') do |dir|
      expected = File.join(SCRIPT_DIR, 'customuberbarwebuidoll.png')
      assert_equal [1060, 1484], art.doll_dimensions(expected)
      assert art.ensure(dir, doll: expected).key?(:doll)
      wrong_size = File.join(dir, 'small.png')
      art.png(wrong_size, 2, 3) { [0, 0, 0, 0] }
      broken = File.join(dir, 'broken.png')
      File.binwrite(broken, 'not a PNG')
      [wrong_size, broken].each do |path|
        warned = false
        names = art.ensure(dir, doll: path) { warned = true }
        assert warned
        refute names.key?(:doll)
        assert names.key?(:figure)
      end
    end
  end

  def with_method(target, name, replacement)
    previous = target.method(name)
    target.define_singleton_method(name) { |*args, **keywords, &block| replacement.call(*args, **keywords, &block) }
    yield
  ensure
    target.define_singleton_method(name, previous)
  end

  def render_webui
    builder = Lich::WebUI::TreeBuilder.new(owner: $owner, page_id: 'uberbar', title: 'Replay',
                                           root_props: @page_options.fetch(:props))
    @render.call(builder)
    @tree = builder.build
    @composite = @tree.each.find { |node| node.type == :composite }
    assert @composite
    assert @composite.props[:layers].any? { |layer| layer[:src].to_s.end_with?('customuberbarwebuidoll.png') }
    @binding = builder.bindings.fetch([@composite.cid, :region_activate])
  end

  def drive_browser_callbacks(_page)
    handler = @page_options.fetch(:on)
    handler.fetch(:configure).call(OpenStruct.new(payload: { width: 350, height: 520, position: [20, 30] }))
    %w[head bg_button bg_1].each { |region| @binding.call(OpenStruct.new(payload: { region: region })) }
    handler.fetch(:close).call
    true
  end
end
