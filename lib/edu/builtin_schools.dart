import 'package:superxd/domain/school_profile.dart';

const builtinKingoOrigin = 'http://42.247.18.146';
const builtinSchools = [builtinKingoSchool, builtinGenchSchool];
const builtinGenchSchool = SchoolProfile(
  id: 'shanghai-jianqiao',
  name: '上海建桥学院',
  aliases: ['建桥', 'SJQU', 'SHJQXY', 'my.gench.edu.cn', 'Jian Qiao'],
  adapterId: genchAdapterId,
  // 仅用作独立本机库的命名空间，不与任何在线教务身份共用。
  origin: 'https://gench.invalid',
);
const builtinKingoUserAgent = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36';

const builtinKingoSchool = SchoolProfile(
  id: 'shandong-modern',
  name: '山东现代学院',
  adapterId: 'builtin.kingo',
  origin: builtinKingoOrigin,
  options: {
    'userAgent': builtinKingoUserAgent,
    'dataQuota': 6,
    'dataWindowMs': 10000,
    'bellsSchoolName': '山东现代学院',
  },
);
