# Offline policy tests. The fixture never touches a checkout or invokes Xcode.
require_relative 'build_cache'
require 'tmpdir'

class CacheFixture < BuildCache
  attr_accessor :branch, :dirty, :busy, :tracked, :version
  def git(*args)
    case args.first
    when 'ls-files' then tracked ? 'protected' : ''
    when 'rev-parse' then @root
    else raise 'unexpected git call'
    end
  end
  def snapshot
    [branch || 'main', 'a'*40, !dirty]
  end
  def toolchain
    version || 'test-xcode'
  end
  def verify_idle(_dirs)
    raise 'cache busy' if busy
  end
end

def refused(message)
  yield
  raise 'unexpected admission'
rescue RuntimeError => e
  raise unless e.message.include?(message)
end

base = ENV.fetch('TTR_SCRATCH_ROOT') { ENV.fetch('BUILD_CACHE_TEST_ROOT') }
BuildCache::LAYOUT.each_key do |profile|
  Dir.mktmpdir('policy-',base) do |root|
    cache = CacheFixture.new(root,profile)
    slot = File.join(cache.path,'Build/Intermediates.noindex')
    product = File.join(cache.path,'Build/Products/Debug')
    index = File.join(cache.path,'Index.noindex')
    protect = %w[SourcePackages Logs Build/Products/Release TestResults].map { |d| File.join(cache.path,d) }
    protect.each { |d| FileUtils.mkdir_p(d); File.write(d+'/keep','original') }
    build = lambda do |seconds|
      cache.run('compile',scheduled:false) do |c|
        FileUtils.mkdir_p(slot)
        File.write(slot+'/warm','yes')
        c.build_seconds(seconds)
      end
    end
    if profile == :cold
      package = File.join(root,'Packages/ColdSpotDiagnostics/.build')
      FileUtils.mkdir_p(package+'/checkouts')
      FileUtils.mkdir_p(package+'/out/Products/Release')
      cache.run('packages',scheduled:true) { FileUtils.mkdir_p(package+'/out/Products/Debug') }
      raise unless File.directory?(package+'/out/Products/Release')
      raise if File.exist?(package+'/out/Products/Debug') || !File.directory?(package+'/checkouts')
    end
    build.call(2)
    cache.run('compile',scheduled:false) do
      raise unless File.exist?(slot+'/warm')
      refused('busy') { CacheFixture.new(root,profile).run('racer') { raise } }
    end
    cache.branch='feature'
    cache.busy=true
    refused('busy') { build.call(3) }
    cache.busy=false
    cache.tracked=true
    refused('tracked') { build.call(3) }
    cache.tracked=false
    File.write(slot+'/.keep','pinned')
    refused('pinned') { build.call(3) }
    File.unlink(slot+'/.keep')
    cache.run('compile',scheduled:false) do |c|
      raise if File.exist?(slot)
      FileUtils.mkdir_p(product)
      c.build_seconds(14)
    end
    build.call(3)
    raise unless cache.read['runs'].last['switch_penalty_s']==11
    cache.branch='nightly'
    refused('test failed') do
      cache.run('ci',scheduled:true) { FileUtils.mkdir_p(index); raise 'test failed' }
    end
    raise if File.exist?(index) || cache.read['runs'].last['success']
    raise unless File.directory?(product) && cache.read['branch']=='feature'
    begin
      cache.run('cancel',scheduled:true) { FileUtils.mkdir_p(index); raise Interrupt }
    rescue Interrupt
      raise if File.exist?(index)
    end
    cache.busy=true
    refused('busy') { cache.run('ci',scheduled:true) { FileUtils.mkdir_p(index) } }
    raise unless cache.read['temporary'] && File.directory?(index)
    cache.busy=false
    cache.run('ci',scheduled:true) { raise if File.exist?(index); FileUtils.mkdir_p(index) }
    raise if File.exist?(index) || cache.read.key?('temporary')
    cache.branch='next'
    build.call(20)
    cache.version='changed'
    build.call(1)
    raise if cache.read['runs'].last['switch_penalty_s']
    cache.branch='dirty'
    cache.dirty=true
    build.call(7)
    build.call(1)
    raise if cache.read['runs'].last['switch_penalty_s']
    File.symlink(protect.first,index)
    refused('unsafe') { build.call(1) }
    File.unlink(index)
    101.times { build.call(1) }
    raise unless cache.read['runs'].size==100
    File.rename(slot,slot+'.original')
    FileUtils.mkdir_p(slot)
    cache.branch='other'
    refused('identity changed') { build.call(1) }
    raise unless protect.all? { |d| File.read(d+'/keep')=='original' }
    puts "#{profile}: cache lifecycle passed"
  end
end
