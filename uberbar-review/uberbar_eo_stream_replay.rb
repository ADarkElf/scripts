# frozen_string_literal: true

support = File.join(__dir__, 'orbcharge-lich-5.25.1', 'spec', 'support', 'stream_replay')
require File.join(support, 'driver')
require File.join(support, 'fixture')

class UberBarStreamReplay < StreamReplay::Driver
  ROOT = File.expand_path('..', __dir__)
  LAUNCHER = <<~'RUBY'
    $frontend = '__FRONTEND__'
    Stats.define_singleton_method(:level) { 100 }
    Stats.define_singleton_method(:prof) { 'Commoner' }
    Society.define_singleton_method(:status) { 'None' }
    Room.define_singleton_method(:current) { Struct.new(:id).new(100) }
    Settings.set_script_settings(CharSettings.active_scope, :settings, {
      'display-resources' => true, 'display-favor' => false, 'display-shadow-essence' => false
    }, script_name: 'uberbar_eo')
    Script.start('uberbar_eo')
    loop { sleep 0.1 }
  RUBY

  private

  def child_args(tmp, port)
    %w[gameobj-data.xml effect-list.xml].each { |name| FileUtils.cp(File.join(ROOT, 'data', name), File.join(tmp, 'data', name)) }
    scripts = File.join(tmp, 'scripts')
    FileUtils.cp(File.join(ROOT, 'scripts', 'uberbar_eo.lic'), scripts)
    File.write(File.join(scripts, 'uberbar_replay.lic'), LAUNCHER.sub('__FRONTEND__', @frontend))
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
  <ROUND_TIME_CHECK>
  An unrelated creature arrives.
  Exp to next TP: 100 Exp to next ATP: 25,852
  PTPs/MTPs: 1/2 ATPs: 76
  <output class=""/>
  Your mind can't take much more of this!  You must rest!
  You feel a strange sense of serenity and find that you are able to reflect on recent events with uncommon clarity and understanding.
  You feel a heightened understanding of events around you.
  You currently are enlightened, earning +100% base experience until 1/4/2030 at 14:16 elven time standard.
  <prompt time="1797011251">&gt;</prompt>
  <!-- await-sent: \bresource\s -->
  <output class="mono"/>
  Health: 100/<pushBold/>100<popBold/> Mana: 100/100 Stamina: 100/100 Spirit: 10/10

  <dialogData id='ReplayResource'><label id='visible' value='KEEP RESOURCE STATE'/></dialogData>
  Motes of Tranquility: 3/50,000 (Weekly) 4/200,000 (Total)
  <output class=""/>
  <prompt time="1797011252">&gt;</prompt>
  <!-- await-output: 25852 until next ATP -->
  <SCROLL_CHECK>
XML

%w[saga wrayth].each do |frontend|
  checks = frontend == 'saga' ? {
    '<ROUND_TIME_CHECK>' => '<!-- await-output: RT [1-9]\d*s\s+\|\s+Cast RT -->',
    '<SCROLL_CHECK>' => '<!-- await-output: XP bonuses: 100% -->'
  } : { "<ROUND_TIME_CHECK>\n" => '', "<SCROLL_CHECK>\n" => '' }
  fixture = stream.gsub(Regexp.union(checks.keys), checks)
  result = UberBarStreamReplay.new(StreamReplay::Fixture.new('uberbar_eo.xml', fixture), frontend: frontend).run
  abort result.warnings.join("\n") unless result.warnings.empty?
  %w[THIS RESOURCE].each do |tag|
    raise "#{frontend}: unrelated dialog disappeared" unless result.stdout.include?("KEEP #{tag} STATE")
  end
  raise "#{frontend}: unrelated text disappeared" unless result.stdout.include?('An unrelated creature arrives.')
  leaks = ['Field Exp: 100/1,000', "Your mind can't take much more", 'strange sense of serenity',
           'heightened understanding', 'earning +100%', 'Motes of Tranquility: 3/50,000',
           '<prompt time="1797011251"', '<prompt time="1797011252"']
  leaks.each { |line| raise "#{frontend}: quiet report leaked #{line}" if result.stdout.include?(line) }
  puts "UberBar #{frontend} stream replay passed"
end
