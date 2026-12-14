# frozen_string_literal: true

support = File.join(__dir__, 'orbcharge-lich-5.25.1', 'spec', 'support', 'stream_replay')
require File.join(support, 'driver')
require File.join(support, 'fixture')

class UberBarStreamReplay < StreamReplay::Driver
  ROOT = File.expand_path('..', __dir__)
  LAUNCHER = <<~'RUBY'
    $frontend = 'saga'
    Stats.define_singleton_method(:level) { 100 }
    Stats.define_singleton_method(:prof) { 'Commoner' }
    Society.define_singleton_method(:status) { 'None' }
    Room.define_singleton_method(:current) { Struct.new(:id).new(100) }
    Settings.set_script_settings(CharSettings.active_scope, :settings, {
      'display-resources' => false, 'display-favor' => false, 'display-shadow-essence' => false
    }, script_name: 'uberbar_eo')
    Script.start('uberbar_eo')
    loop { sleep 0.1 }
  RUBY

  private

  def child_args(tmp, port)
    %w[gameobj-data.xml effect-list.xml].each { |name| FileUtils.cp(File.join(ROOT, 'data', name), File.join(tmp, 'data', name)) }
    scripts = File.join(tmp, 'scripts')
    FileUtils.cp(File.join(ROOT, 'scripts', 'uberbar_eo.lic'), scripts)
    File.write(File.join(scripts, 'uberbar_replay.lic'), LAUNCHER)
    super.map do |arg|
      case arg
      when 'lich.rbw' then File.join(ROOT, 'lich.rbw')
      when '--start-scripts=replay_probe' then "#{arg},uberbar_replay"
      else arg
      end
    end
  end

  def feed(conn, snapshot_path)
    super
  rescue Timeout::Error
    warn @stdout.lines.grep(/uberbar|error|ubroundtime|ubascnext/i).last(8).join
    raise
  end
end

stream = <<~'XML'
  <mode id="GAME"/>
  <playerID id='700001'/>
  <settingsInfo client="1.0.1.28" major="32" crc='1009451187' instance='GS4'/>
  <app char="Aldric" game="GS" title="GemStone IV: Aldric"/>
  <dialogData id='injuries'><radio id='bothRad' value='1'/></dialogData>
  <dialogData id='minivitals'><progressBar id='health' value='100' text='health 100/100'/><progressBar id='mana' value='100' text='mana 100/100'/><progressBar id='stamina' value='100' text='stamina 100/100'/><progressBar id='spirit' value='100' text='spirit 10/10'/></dialogData>
  <streamWindow id="main" title="Story" location="center" target="drop" resident="true"/>
  <endSetup/>
  ### stream-replay:body-below ###
  <dialogData id='expr'><progressBar id='mindState' value='0' text='clear' field_exp='100' max_field_exp='1000' ascension_exp='3000' exp='2400'/><progressBar id='nextLvlPB' value='100' text='2400 experience'/></dialogData>
  <prompt time="1797011250">&gt;</prompt>
  <!-- await-sent: \bexp\s -->
  <output class="mono"/>
  Level: 100 Fame: 100
  Experience: 2,400 Field Exp: 100/1,000
  <roundTime value="1797011258"/>
  <castTime value="1797011260"/>
  <dialogData id='ReplayUnrelated'><label id='visible' value='KEEP THIS STATE'/></dialogData>
  <!-- await-output: RT [1-9]\d*s\s+\|\s+Cast RT -->
  Exp to next TP: 100 Exp to next ATP: 25,852
  PTPs/MTPs: 1/2 ATPs: 76
  <output class=""/>
  <prompt time="1797011251">&gt;</prompt>
  <!-- await-output: 25852 until next ATP -->
XML
result = UberBarStreamReplay.new(StreamReplay::Fixture.new('uberbar_eo.xml', stream)).run
abort result.warnings.join("\n") unless result.warnings.empty?
raise 'unrelated dialog disappeared' unless result.stdout.include?('KEEP THIS STATE')
raise 'experience report leaked into Story' if result.stdout.include?('Field Exp: 100/1,000')
puts 'UberBar native stream replay passed'
