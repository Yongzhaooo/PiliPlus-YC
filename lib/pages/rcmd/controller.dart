import 'dart:math' show min;

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/common/common_controller.dart'
    show RefreshImplMixin;
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

class RcmdController extends CommonListController with RefreshImplMixin {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  /// 刷新时填满 3/4 屏所需的条数，由页面按实际布局计算
  int? Function()? refreshCount;

  static const _maxPageSize = 30;
  static const _maxRefreshRequests = 4;

  /// 本次刷新额外请求的页数
  int _extraPages = 0;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    // 等首帧布局完成，才知道一屏能放几条
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isClosed) queryData();
    });
  }

  @override
  Future<LoadingState> customGetData() async {
    _extraPages = 0;
    final source = rcmdSource;
    final target = page == 0 ? refreshCount?.call() : null;
    final res = await _fetch(source, page, target);
    if (target == null) return res;
    // 接口单次条数有限，且广告、屏蔽项会被过滤，不够时继续取
    if (res case Success(response: final List list)) {
      while (list.isNotEmpty &&
          list.length < target &&
          _extraPages < _maxRefreshRequests - 1) {
        final more = await _fetch(
          source,
          page + _extraPages + 1,
          target - list.length,
        );
        if (more case Success(response: final List items)
            when items.isNotEmpty) {
          list.addAll(items);
          _extraPages++;
        } else {
          break;
        }
      }
    }
    return res;
  }

  /// [count] 为空时使用各来源默认的每页条数；App 接口不支持指定条数
  Future<LoadingState> _fetch(RcmdSource source, int page, int? count) {
    final ps = count == null ? null : min(count, _maxPageSize);
    return switch (source) {
      RcmdSource.app => VideoHttp.rcmdVideoListApp(freshIdx: page),
      // 桌面端：与官方 Windows 客户端一致，每次请求 30 条
      RcmdSource.desktop => VideoHttp.rcmdVideoList(
        freshIdx: page,
        ps: ps ?? 30,
        desktop: true,
      ),
      RcmdSource.web => VideoHttp.rcmdVideoList(
        freshIdx: page,
        ps: ps ?? 20,
      ),
    };
  }

  @override
  bool handleError(String? errMsg) {
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
    page += _extraPages;
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
