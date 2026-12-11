require 'yaml'
require 'json'
require 'digest'
require 'fileutils'
require 'open3'
require 'uri'

APP = '/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo'
CONFIG = File.expand_path('~/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev')
ASSETS = File.expand_path('~/Library/Application Support/clash-guard-reapply')
EXIT_GROUP = '海外出口'
JUMP = '跳板'

def yaml(path)
  YAML.safe_load(File.read(path), aliases: true) || {}
end

def save(path, value)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, YAML.dump(value))
end

def safe_file(item)
  name = item.fetch('file')
  raise '配置档案文件名无效' unless /\A[a-zA-Z0-9_.-]+\.yaml\z/.match?(name)
  "profiles/#{name}"
end

def profile_paths(root)
  profile = yaml("#{root}/profiles.yaml")
  items = profile.fetch('items')
  id = profile.fetch('current')
  raise '当前订阅与上次验收时不同，未自动切换订阅' unless id == File.read("#{ASSETS}/profile-id").strip
  active = items.find { |item| item['uid'] == id }
  raise '找不到当前订阅' unless active
  targets = %w[merge rules proxies].map do |kind|
    extension = active.fetch('option').fetch(kind)
    references = items.count { |item| (item['option'] || {})[kind] == extension }
    raise '发现与其他订阅共用的覆写，无法安全写入' unless references == 1
    safe_file(items.find { |item| item['uid'] == extension } || {})
  end
  [id, safe_file(active), targets]
end

def prepare(backup)
  source = "#{backup}/config"
  stage = "#{backup}/stage"
  id, subscription, (merge_file, rules_file, proxies_file) = profile_paths(source)
  overlay = yaml("#{ASSETS}/merge.yaml")
  extensions = yaml("#{ASSETS}/proxies.yaml")
  residential = extensions.fetch('prepend').find { |node| node['type'] == 'socks5' && node['dialer-proxy'] == JUMP }
  raise '本地样板缺少住宅代理' unless residential && residential['udp'] == false
  nodes = yaml("#{source}/#{subscription}").fetch('proxies')
  cached_names = nodes.map { |node| node.fetch('name') }
  jump = overlay.fetch('proxy-groups').find { |group| group['name'] == JUMP }.fetch('proxies')
  raise '订阅更新后找不到上次选定的跳板' unless cached_names.include?(jump.first)
  jump.select! { |name| cached_names.include?(name) }

  base = yaml("#{source}/config.yaml")
  base['ipv6'] = false
  base['mode'] = 'rule'
  base.fetch('tun')['dns-hijack'] = %w[any:53 tcp://any:53]
  verge = yaml("#{source}/verge.yaml")
  verge['enable_tun_mode'] = true
  verge['enable_auto_launch'] = true
  verge['enable_dns_settings'] = false
  per_profile = (verge['profile_dns_settings'] || {})[id]
  case per_profile
  when Hash then per_profile['enabled'] = false
  when true then verge['profile_dns_settings'][id] = false
  when false, nil then nil
  else raise '客户端的 DNS 覆写配置格式发生变化'
  end
  save("#{stage}/#{merge_file}", overlay)
  save("#{stage}/#{rules_file}", yaml("#{ASSETS}/rules.yaml"))
  save("#{stage}/#{proxies_file}", extensions)
  save("#{stage}/config.yaml", base)
  save("#{stage}/verge.yaml", verge)

  trial = yaml("#{source}/clash-verge.yaml")
  trial.merge!(overlay)
  trial['mode'] = 'rule'
  trial.fetch('tun')['dns-hijack'] = base['tun']['dns-hijack']
  names = (extensions['prepend'] || []).map { |node| node['name'] } + (extensions['delete'] || [])
  trial['proxies'] = (extensions['prepend'] || []) + nodes.reject { |node| names.include?(node['name']) } + (extensions['append'] || [])
  runtime = "#{stage}/runtime"
  FileUtils.mkdir_p(runtime)
  FileUtils.cp_r("#{ASSETS}/guard-rules", runtime)
  %w[geosite.dat geoip.dat ASN.mmdb Country.mmdb].each do |file|
    origin = "#{source}/#{file}"
    FileUtils.cp(origin, runtime) if File.file?(origin)
  end
  save("#{runtime}/trial.yaml", trial)
  output, err, rc = Open3.capture3(APP, '-t', '-d', runtime, '-f', "#{runtime}/trial.yaml")
  File.write("#{backup}/syntax.log", output + err)
  raise 'Mihomo 未通过预演，请查看备份目录的 syntax.log' unless rc.success?

  changes = [merge_file, rules_file, proxies_file, 'config.yaml', 'verge.yaml']
  hashes = (changes + ['profiles.yaml', subscription]).to_h do |file|
    [file, Digest::SHA256.file("#{source}/#{file}").hexdigest]
  end
  File.write("#{stage}/manifest.json", JSON.generate({'hashes' => hashes, 'changes' => changes}))
  puts "已保留订阅，样板匹配 #{jump.length} 个跳板选项，Mihomo 预演通过。"
end

def manifest(backup)
  JSON.parse(File.read("#{backup}/stage/manifest.json"))
end

def unchanged(backup)
  manifest(backup).fetch('hashes').all? do |file, hash|
    Digest::SHA256.file("#{CONFIG}/#{file}").hexdigest == hash
  end
end

def replace(src, dst)
  raise '目标是符号链接' if File.symlink?(dst)
  temp = "#{dst}.clash-guard-#{Process.pid}"
  FileUtils.install(src, temp, mode: 0o600)
  File.rename(temp, dst)
end

def apply(backup)
  raise '配置或订阅在准备后发生变化，请重跑' unless unchanged(backup)
  File.write("#{backup}/stage/writes-started", "1\n")
  manifest(backup).fetch('changes').each { |file| replace("#{backup}/stage/#{file}", "#{CONFIG}/#{file}") }
  FileUtils.mkdir_p("#{CONFIG}/guard-rules")
  %w[direct.yaml cncidr.yaml].each do |file|
    target = "#{CONFIG}/guard-rules/#{file}"
    replace("#{backup}/stage/runtime/guard-rules/#{file}", target) unless File.file?(target)
  end
end

def rollback(backup)
  failures = []
  manifest(backup).fetch('changes').each do |file|
    begin
      replace("#{backup}/config/#{file}", "#{CONFIG}/#{file}")
    rescue StandardError
      failures << file
    end
  end
  # Preserve caches that existed before the change. Remove only the two seeded provider files.
  %w[direct.yaml cncidr.yaml].each do |file|
    target = "#{CONFIG}/guard-rules/#{file}"
    unless File.exist?("#{backup}/config/guard-rules/#{file}")
      File.unlink(target) if File.file?(target)
    end
  end
  raise '存在未恢复的文件' unless failures.empty?
end

def api(path, secret, curl_options = [])
  raise '控制器令牌格式无效' unless /\A[[:graph:]]{1,500}\z/.match?(secret)
  header = "header = \"Authorization: Bearer #{secret.gsub(/[\\"]/) { |char| "\\#{char}" }}\"\n"
  socket = "/var/run/clash-verge-service/users/#{Process.uid}/verge-mihomo.sock"
  args = ['-q', '--noproxy', '*', '-fsS', '--max-time', '8', '--unix-socket', socket, '--config', '-']
  out, _, rc = Open3.capture3('/usr/bin/curl', *args, *curl_options, "http://localhost#{path}", stdin_data: header)
  raise 'Mihomo 控制器未返回成功状态' unless rc.success?
  out.empty? ? {} : JSON.parse(out)
end

def escaped(value)
  URI.encode_www_form_component(value).gsub('+', '%20')
end

def live
  conf = yaml("#{CONFIG}/clash-verge.yaml")
  secret = conf.fetch('secret').to_s
  [conf, secret, api('/proxies', secret).fetch('proxies')]
end

def preferred
  yaml("#{ASSETS}/merge.yaml").fetch('proxy-groups').find { |g| g['name'] == JUMP }.fetch('proxies').first
end

def check_delay
  _, secret, proxies = live
  name = preferred
  raise 'Mihomo 当前没有原跳板节点' unless proxies[name]
  query = URI.encode_www_form('url' => 'https://www.gstatic.com/generate_204', 'timeout' => '4500')
  latency = api("/proxies/#{escaped(name)}/delay?#{query}", secret)['delay']
  raise '原跳板测速未通过' unless latency.is_a?(Numeric) && latency.positive?
  puts "原跳板测速 #{latency} ms。"
end

def verify(select = false)
  conf, secret, proxies = live
  verge = yaml("#{CONFIG}/verge.yaml")
  config = api('/configs', secret)
  tun = config.fetch('tun')
  rules = api('/rules', secret).fetch('rules')
  group = proxies.fetch(EXIT_GROUP)
  jump = proxies.fetch(JUMP)
  leaf = proxies.fetch(group.fetch('now'))
  dns = conf.fetch('dns')
  providers = conf.fetch('rule-providers')
  geo = rules.index { |r| r.values_at('type', 'payload', 'proxy') == ['GeoSite', 'geolocation-!cn', EXIT_GROUP] }
  direct = rules.index { |r| r.values_at('type', 'payload', 'proxy') == ['RuleSet', 'guard-cn-direct', 'DIRECT'] }
  cidr = rules.index { |r| r.values_at('type', 'payload', 'proxy') == ['RuleSet', 'guard-cn-cidr', 'DIRECT'] }
  expected = yaml("#{ASSETS}/merge.yaml")
  expected_rules = expected.fetch('rules')
  raise 'Clash 运行态与样板不符' unless
    config.values_at('mode', 'ipv6', 'mixed-port') == ['rule', false, 7897] &&
    tun.values_at('enable', 'device', 'auto-route') == [true, 'utun1024', true] &&
    (%w[any:53 tcp://any:53] - tun.fetch('dns-hijack')).empty? &&
    verge.values_at('enable_tun_mode', 'enable_auto_launch', 'enable_dns_settings') == [true, true, false] &&
    group['type'] == 'Selector' && group['all'] == [group['now']] &&
    leaf.values_at('type', 'udp', 'dialer-proxy') == ['Socks5', false, JUMP] &&
    jump['type'] == 'Selector' && jump.fetch('all').include?(preferred) &&
    geo && direct && cidr && geo < direct && direct < cidr &&
    rules.last.values_at('type', 'proxy') == ['Match', EXIT_GROUP] &&
    expected_rules.all? { |rule| conf.fetch('rules').include?(rule) } &&
    expected.fetch('dns').all? { |key, value| dns[key] == value } &&
    expected.fetch('rule-providers').all? { |key, value| value.all? { |field, v| providers.dig(key, field) == v } }
  if jump['now'] != preferred
    raise '当前跳板与样板不同' unless select
    check_delay
    api("/proxies/#{escaped(JUMP)}", secret,
        ['--request', 'PUT', '--header', 'Content-Type: application/json', '--data', JSON.generate('name' => preferred)])
    return verify
  end
  puts '规则、TUN、DNS、两份国内规则源、手动出口与原跳板已核对。'
end

begin
  command, path = ARGV
  case command
  when 'prepare' then prepare(path)
  when 'unchanged' then exit(unchanged(path) ? 0 : 1)
  when 'apply' then apply(path)
  when 'rollback' then rollback(path)
  when 'delay' then check_delay
  when 'verify' then verify
  when 'select' then verify(true)
  else raise '未知命令'
  end
rescue StandardError => error
  warn error.instance_of?(RuntimeError) ? error.message : "处理配置失败（#{error.class}）。"
  exit 1
end
